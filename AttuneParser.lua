-- ============================================================================
-- AttuneParser.lua (WoW Prime 3.3.5a)
-- Standalone server-synced absorption, stats & progression parser.
-- Serves as a shared bridge for TalorianTP and future recommendation addons.
-- Safe against taint (never mutates Blizzard/FrameXML globals) and #134 crashes
-- (warmer throttles outside combat and instances).
-- ============================================================================

local AP = _G.AttuneParser or {}
_G.AttuneParser = AP

AP.VERSION = "1.7.0"
AP.VERSION_SIG = "F6g0tokM37lvBTqlwoGS-Vm3D_F1iOp9xSvqim8L0TThmuUcu-3h_KCcQ8M9WDEAqMl7Cvp0t_1rQj6svjE5s1wL5nP-V4ki9XhHs1MnpH2GPZYsGEGPNtea4CHTtqJ1i0ZSW4SfMTVodH_cCUa_GW2qi7BY-dHDvv0ICMOxjic"
AP.GITHUB_URL = "https://github.com/Soodoqie/AttuneParser/releases/latest"
AP.RELEASES_URL = AP.GITHUB_URL
AP.TELEGRAM_URL = "https://t.me/sodooqie"
AP.Data = AP.Data or {}

-- User-confirmed server tier defaults (replaced live when ASMSG_ATTUNE_TIERS arrives)
AP.TIER_NAMES = {
    [0] = "Обычный",
    [1] = "Эпический",
    [2] = "Легендарный",
    [3] = "Титанический",
}
AP.TIER_PCT = {
    [0] = 20,
    [1] = 30,
    [2] = 50,
    [3] = 90,
}
AP.TIER_SOURCE = "default"
AP.MAX_TIER = 3

AP.STAT_NAMES = {
    [4] = "Сила", [3] = "Ловкость", [7] = "Выносливость", [5] = "Интеллект", [6] = "Дух",
    [38] = "Сила атаки", [39] = "Сила атаки (дальн.)", [45] = "Сила заклинаний",
    [32] = "Крит. удар", [19] = "Крит в ближнем бою", [20] = "Крит в дальнем бою", [21] = "Крит заклинаний",
    [36] = "Скорость", [28] = "Скорость в ближнем бою", [29] = "Скорость дальнего боя", [30] = "Скорость заклинаний",
    [31] = "Меткость", [16] = "Меткость в ближнем бою", [17] = "Меткость дальнего боя", [18] = "Меткость заклинаний",
    [37] = "Мастерство", [44] = "Пробивание брони", [35] = "Устойчивость",
    [47] = "Проникающая способность", [43] = "Восстановление маны", [46] = "Восстановление здоровья",
    [12] = "Защита", [13] = "Уклонение", [14] = "Парирование",
    [15] = "Рейтинг блока", [48] = "Показатель блока",
    [1000] = "Броня", [1] = "Здоровье",
}

AP.STAT_ORDER = {
    4, 3, 7, 5, 6, 38, 39, 45,
    32, 19, 20, 21, 36, 28, 29, 30, 31, 16, 17, 18,
    37, 44, 35, 47, 43, 46, 12, 13, 14, 15, 48,
}

-- Server runtime state
AP.SOURCE_TYPES = {
    [1] = "Существо", [2] = "Объект", [3] = "Продавец", [4] = "Задание",
    [5] = "Рыбалка", [6] = "Снятие шкур", [7] = "Ремесло", [8] = "Эпохальный ключ",
    [10] = "Награда поиска подземелий",
}
AP.QUAL_HEX = {
    [0] = "|cff9d9d9d",
    [1] = "|cffffffff",
    [2] = "|cff1eff00",
    [3] = "|cff0070dd",
    [4] = "|cffa335ee",
    [5] = "|cffff8000",
}

local SERVER_PLAYER_DIST = {
    WHISPER = true, PARTY = true, RAID = true, GUILD = true,
    OFFICER = true, BATTLEGROUND = true, CHANNEL = true,
}

function AP.IsCombatLocked()
    return (type(InCombatLockdown) == "function" and InCombatLockdown() and true) or false
end

function AP.IsInCombat()
    return AP.IsCombatLocked()
        or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player") and true)
        or false
end

AP.CHAT_PREFIX = "|cff38bdf8[AttuneParser]|r "

function AP.Chat(msg)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(msg)
    end
end

function AP.Print(msg, prefix)
    AP.Chat((prefix or AP.CHAT_PREFIX) .. tostring(msg or ""))
end

function AP.HasBitMask(mask, flag)
    mask = math.floor(tonumber(mask) or 0)
    flag = tonumber(flag)
    if not flag or flag <= 0 then return false end
    flag = math.floor(flag)
    if bit and bit.band and flag < 2147483648 and mask < 2147483648 and mask >= 0 then
        return bit.band(mask, flag) ~= 0
    end
    return (math.floor(mask / flag) % 2) == 1
end

function AP.HasBit(mask, bitIdx)
    bitIdx = math.floor(tonumber(bitIdx) or 0)
    if bitIdx < 0 then return false end
    return AP.HasBitMask(mask, math.floor(2 ^ bitIdx))
end

function AP.ClampTwoDiffMask(dMask)
    local clamped = 0
    if AP.HasBitMask(dMask, 1) or AP.HasBitMask(dMask, 4) then clamped = clamped + 1 end
    if AP.HasBitMask(dMask, 2) or AP.HasBitMask(dMask, 8) then clamped = clamped + 2 end
    return clamped
end

function AP.IsServerAddonMsg(dist, sender)
    if dist and SERVER_PLAYER_DIST[dist] and sender and sender ~= "" and type(UnitName) == "function" then
        local me = UnitName("player")
        local bare = tostring(sender):match("^([^%-]+)") or sender
        if me and me ~= "" and bare ~= me then
            return false
        end
    end
    return true
end

-- Post-hooks do not expose the return value. For our own calls record a
-- successful send explicitly, so a failed transport never consumes a cooldown.
local ownCallDepth = 0
local function CallTransport(fn, ...)
    ownCallDepth = ownCallDepth + 1
    local ok, result = pcall(fn, ...)
    ownCallDepth = ownCallDepth - 1
    return ok and result ~= false, result
end
local lastRaidInfoAt, lastQuestQueryAt = -math.huge, -math.huge

function AP.SendServerWhisp(prefix, body)
    if type(SendAddonMessage) ~= "function" then return false end
    local me = type(UnitName) == "function" and UnitName("player")
    if not me or me == "" then return false end
    local ok, result = CallTransport(SendAddonMessage, prefix, body or "", "WHISPER", me)
    if ok and type(GetTime) == "function" then
        AP._lastAddonWhispAt = GetTime()
        if AP._observeSync then AP._observeSync(prefix, AP._lastAddonWhispAt, body) end
    end
    return ok, result
end

-- Observe native traffic without replacing the client's functions. Only our
-- own queues yield to a matching request, never the native UI.
function AP.InstallWhisperObserver()
    if type(hooksecurefunc) ~= "function" then return false end
    local function MarkNativeWhisper(prefix, body)
        if ownCallDepth == 0 and type(GetTime) == "function" then
            AP._lastAddonWhispAt = GetTime()
            if AP._observeSync then AP._observeSync(prefix, AP._lastAddonWhispAt, body, true) end
        end
    end
    local ssm = rawget(_G, "SendServerMessage")
    if type(ssm) == "function" and AP._whispHookedSSM ~= ssm then
        if pcall(hooksecurefunc, "SendServerMessage", MarkNativeWhisper) then
            AP._whispHookedSSM = rawget(_G, "SendServerMessage")
        end
    end
    local sam = rawget(_G, "SendAddonMessage")
    if type(sam) == "function" and AP._whispHookedSAM ~= sam then
        if pcall(hooksecurefunc, "SendAddonMessage", function(prefix, body, dist, target)
            if dist == "WHISPER" then
                local me = type(UnitName) == "function" and UnitName("player")
                if me and me ~= "" and target == me then
                    MarkNativeWhisper(prefix, body)
                end
            end
        end) then
            AP._whispHookedSAM = rawget(_G, "SendAddonMessage")
        end
    end
    if type(RequestRaidInfo) == "function" and AP._raidHook ~= RequestRaidInfo then
        if pcall(hooksecurefunc, "RequestRaidInfo", function()
            if ownCallDepth == 0 then lastRaidInfoAt = GetTime() end
        end) then AP._raidHook = RequestRaidInfo end
    end
    if type(QueryQuestsCompleted) == "function" and AP._questHook ~= QueryQuestsCompleted then
        if pcall(hooksecurefunc, "QueryQuestsCompleted", function()
            if ownCallDepth == 0 then lastQuestQueryAt = GetTime() end
        end) then AP._questHook = QueryQuestsCompleted end
    end
    return true
end
AP.InstallWhisperObserver()

function AP.SafeBagLink(bag, slot)
    if not bag or not slot or type(GetContainerItemLink) ~= "function" then return nil end
    return GetContainerItemLink(bag, slot)
end
AP.serverSummary = AP.serverSummary or nil
AP.serverZones = AP.serverZones or {}         -- [zoneId] = { id, remain, total, name }
AP.serverZoneItems = AP.serverZoneItems or {} -- [topZoneId][entry] = { quality, slot, srcType, absorbed, modeMask, pct, suffix }
AP.serverAbsorbedItems = AP.serverAbsorbedItems or {} -- [entry] = true (O(1) fast lookup)
AP.serverItemSources = AP.serverItemSources or {} -- [entry] = { {st, smp, z, mp, cnt, zn, sn, disp, chance, spawns, sx, sy}, ... }
AP.serverSpawns = AP.serverSpawns or {}      -- [cid] = { {map, zone, x, y}, ... }
AP.serverMilestones = AP.serverMilestones or { loaded = false, count = 0, accCount = 0, list = {}, claimable = 0 }
AP.serverAtz = AP.serverAtz or { loaded = false, on = false, week = 0, cap = 0, titan = 0, tit = {}, byId = {}, lastReqAt = 0 }
AP.ATZ_CAT_NAMES = {
    [1] = "Эпохальные ключи",
    [2] = "Рейд",
    [3] = "Подземелье",
    [4] = "Профессия",
    [5] = "Задания",
    [6] = "Зона мира",
}
AP.forgeEquip = AP.forgeEquip or {}          -- [invSlot] = tier (0..3)
AP.forgeEquipEid = AP.forgeEquipEid or {}    -- [invSlot] = entryId (guards against stale slot tiers after equip swaps)
AP.forgeBag = AP.forgeBag or {}              -- [bag][slot] = tier
AP.forgeBagEid = AP.forgeBagEid or {}        -- [bag][slot] = entryId (guards against stale slot tiers after bag moves)
AP.forgeGuild = AP.forgeGuild or {}          -- [tab][slot] = tier
AP.forgeByEntry = AP.forgeByEntry or {}      -- [entry] = tier
AP._zoneEpoch = AP._zoneEpoch or 1
AP._dataEpoch = AP._dataEpoch or 1
AP._ownedEpoch = AP._ownedEpoch or 1
AP.auctionForge = AP.auctionForge or {}      -- ["entry:buyout:count"] = tier
AP.questCompleted = AP.questCompleted or {}  -- [questId] = true
AP.xItemCache = AP.xItemCache or {}           -- [entry] = { v, m, l, a, s }
AP.activeGift = AP.activeGift or nil
AP.paragon = AP.paragon or { level = 0, curXP = 0, maxXP = 0, loaded = false }
AP.guildAttuneBonusPct = AP.guildAttuneBonusPct or 0
AP.worldLocked80 = AP.worldLocked80 or false
AP.worldLocked80Count = AP.worldLocked80Count or 0
AP.mentorWhere = AP.mentorWhere or nil
AP.PETLOOT_CAPS = AP.PETLOOT_CAPS or { [0] = 100, 200, 350, 500, 700, 1000 }
AP.petLootState = AP.petLootState or { rev = -1, count = 0, total = 0, tier = 0, cap = 100, dspHas = 0, dspSkill = 0, proto = 0, flags = 0, sellMask = 7, vendor = 0, balance = 0, loaded = false }
AP.petLootItems = AP.petLootItems or {}      -- [dbId] = { dbId, itemId, count, forgeTier, absBP, done, sfx, dspReq }
AP.petLootJunk = AP.petLootJunk or { summary = nil, running = nil, askPending = false }
AP.bagum = AP.bagum or { open = false, r1 = 3, r2 = 3, rev1 = 3, rev2 = 3, fee = 1000000, dustEn = false, d = { 0, 0, 0 }, c = { 0, 0, 0, 0 }, frost = 0 }
AP.autoSwap = AP.autoSwap or {
    on = nil, groupMask = nil, qualMask = nil, orderWorst = nil, boeAllowed = nil,
    unlocked = nil, sellMask = nil, srcMask = nil, confirm = nil, active = nil,
    blacklist = {}, blacklistByEntry = {},
}
AP.forgeViewTrade = AP.forgeViewTrade or {}
AP.forgeViewPlayerTrade = AP.forgeViewPlayerTrade or {}
AP.forgeViewInspect = AP.forgeViewInspect or {}
AP.DAILY_GIFT_NAMES = {
    ["Дар Понедельника"] = "mon",
    ["Дар Вторника"]     = "tue",
    ["Дар Среды"]        = "wed",
    ["Дар Четверга"]     = "thu",
    ["Дар Пятницы"]      = "fri",
    ["Дар Субботы"]      = "sat",
    ["Дар Воскресенья"]  = "sun",
}
AP.FORGE_ITEM_IDS = {
    dustEpic = 70017, -- Мерцающая пыль
    dustLeg  = 70018, -- Пылающая пыль
    dustTit  = 70019, -- Астральная пыль
    titanBoxes = { 90628, 90631, 90634, 90636 },
    frostEmblem = 49426,
    triumphEmblem = 47241,
    masteryToken = 70000,
}

AP.ZONE_ICONS = {
    [206]  = "Achievement_Dungeon_UtgardeKeep_Normal",
    [207]  = "INV_Misc_Map_01",
    [209]  = "Achievement_Boss_ArchmageArugal",
    [491]  = "Achievement_Boss_CharlgaRazorflank",
    [717]  = "Achievement_Boss_Bazil_Thredd",
    [718]  = "Achievement_Boss_Mutanus_the_Devourer",
    [719]  = "Achievement_Boss_Bazil_Akumai",
    [721]  = "INV_Misc_Head_Gnome_01",
    [722]  = "Achievement_Boss_Amnennar_the_Coldbringer",
    [796]  = "Spell_Holy_SealOfFury",
    [1176] = "Achievement_Boss_ChiefUkorzSandscalp",
    [1196] = "Achievement_Dungeon_UtgardePinnacle_Normal",
    [1337] = "Achievement_Boss_Archaedas",
    [1417] = "Achievement_Boss_ShadeOfEranikus",
    [1581] = "Achievement_Boss_EdwinVancleef",
    [1583] = "Achievement_Boss_GeneralDrakkisath",
    [1584] = "Achievement_Boss_EmperorDagranThaurissan",
    [1977] = "Achievement_Boss_Hakkar",
    [2017] = "Achievement_Zone_EasternPlaguelands",
    [2057] = "INV_Misc_Book_11",
    [2100] = "Achievement_Boss_PrincessTheradras",
    [2159] = "Achievement_Boss_Onyxia",
    [2366] = "Achievement_Boss_Aeonus_01",
    [2367] = "Achievement_Boss_EpochHunter",
    [2437] = "Achievement_Zone_Durotar",
    [2557] = "Achievement_Zone_Feralas",
    [2677] = "Achievement_Boss_Nefarion",
    [2717] = "Achievement_Boss_Ragnaros",
    [3428] = "Achievement_Boss_CThun",
    [3429] = "Achievement_Boss_OssirianTheUnscarred",
    [3456] = "Achievement_Dungeon_Naxxramas_Normal",
    [3457] = "Achievement_Boss_PrinceMalchezaar_02",
    [3535] = "Spell_Shadow_DeathCoil",
    [3562] = "Achievement_Boss_OmarTheUnscarred_01",
    [3606] = "INV_Offhand_Hyjal_D_01",
    [3607] = "Achievement_Boss_LadyVashj",
    [3713] = "Achievement_Boss_KelidanTheBreaker",
    [3714] = "Achievement_Boss_KargathBladefist_01",
    [3715] = "Achievement_Boss_Warlord_Kalithresh",
    [3716] = "Achievement_Boss_TheBlackStalker",
    [3717] = "Achievement_Boss_Quagmirran",
    [3789] = "Achievement_Boss_Murmur",
    [3790] = "Achievement_Boss_Exarch_Maladaar",
    [3791] = "Achievement_Boss_TalonKingIkiss",
    [3792] = "Achievement_Boss_Nexus_Prince_Shaffar",
    [3805] = "Achievement_Boss_Zuljin",
    [3836] = "Achievement_Boss_Magtheridon",
    [3842] = "Spell_Arcane_PortalShattrath",
    [3845] = "Achievement_Boss_Kael'thasSunstrider_01",
    [3847] = "Achievement_Boss_WarpSplinter",
    [3848] = "Achievement_Boss_Harbinger_Skyriss",
    [3849] = "Achievement_Boss_PathaleonTheCalculator",
    [3923] = "Achievement_Boss_GruulTheDragonkiller",
    [3959] = "Achievement_Boss_Illidan",
    [4075] = "Achievement_Boss_Kiljaedan",
    [4100] = "Achievement_Dungeon_CoTStratholme_Normal",
    [4131] = "Achievement_Boss_Kael'thasSunstrider_01",
    [4196] = "Achievement_Dungeon_Drak'Tharon_Normal",
    [4228] = "Achievement_Dungeon_Nexus80_Normal",
    [4264] = "Achievement_Dungeon_Ulduar77_Normal",
    [4265] = "Achievement_Dungeon_Nexus70_Normal",
    [4272] = "Achievement_Dungeon_Ulduar80_Normal",
    [4273] = "Achievement_Dungeon_UlduarRaid_Misc_01",
    [4277] = "Achievement_Dungeon_AzjolLowercity_Normal",
    [4415] = "Achievement_Dungeon_TheVioletHold_Normal",
    [4416] = "Achievement_Dungeon_Gundrak_Normal",
    [4493] = "Achievement_Boss_Sartharion_01",
    [4494] = "Achievement_Dungeon_AzjolUppercity_Normal",
    [4500] = "Achievement_Boss_Malygos_01",
    [4603] = "INV_Misc_Statue_07",
    [4722] = "Achievement_Reputation_ArgentCrusader",
    [4723] = "Achievement_Reputation_ArgentCrusader",
    [4809] = "Achievement_Dungeon_Icecrown_ForgeofSouls",
    [4812] = "Achievement_Boss_LichKing",
    [4813] = "Achievement_Dungeon_Icecrown_PitofSaron",
    [4820] = "Achievement_Dungeon_Icecrown_HallsofReflection",
    [4987] = "Spell_Shadow_Twilight",
}

function AP.FormatMult(m)
    m = tonumber(m) or 1
    local s = string.format("%.2f", m)
    s = s:gsub("0+$", ""):gsub("%.$", "")
    return (s == "" or s == "-0") and "1" or s
end

function AP.FormatStatValue(val)
    val = math.floor(tonumber(val) or 0)
    if val >= 1000 then
        local hi = math.floor(val / 1000)
        local lo = val % 1000
        return string.format("%d %03d", hi, lo)
    end
    return tostring(val)
end

function AP.FormatShortNum(v)
    v = tonumber(v) or 0
    if v >= 1e9 then return string.format("%.2f млрд", v / 1e9)
    elseif v >= 1e6 then return string.format("%.2f млн", v / 1e6)
    elseif v >= 1e3 then return string.format("%.1f тыс.", v / 1e3)
    end
    return string.format("%.0f", v)
end

function AP.FormatGold(copper)
    copper = math.floor(math.max(0, tonumber(copper) or 0))
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local gs = tostring(g):reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^%s+", "")
    if s > 0 then
        return string.format("%s зол. %02d сер.", gs, s)
    end
    return gs .. " зол."
end

function AP.ResolveIcon(iconName, fallback)
    if not iconName or iconName == "" then
        return fallback or "Interface\\Icons\\INV_Misc_QuestionMark"
    end
    if iconName:find("\\", 1, true) then return iconName end
    return "Interface\\Icons\\" .. iconName
end

function AP.RegisterSpecialFrame(name)
    if not name or type(_G.UISpecialFrames) ~= "table" then return end
    for i = 1, #_G.UISpecialFrames do
        if _G.UISpecialFrames[i] == name then return end
    end
    table.insert(_G.UISpecialFrames, name)
end

function AP:GetZoneIcon(zoneId, isRaid, isInstanceZone)
    local ic = AP.ZONE_ICONS and AP.ZONE_ICONS[zoneId]
    if ic then
        return AP.ResolveIcon(ic)
    end
    if isRaid == true then
        return "Interface\\Icons\\Achievement_Dungeon_GloryoftheRaider"
    elseif isInstanceZone ~= false then
        return "Interface\\Icons\\Achievement_Dungeon_Heroic_GloryoftheHero"
    end
    return "Interface\\Icons\\INV_Misc_Map_01"
end

-- ============================================================================
-- Module 1: Scheduler, Callbacks, Helpers & Memoization Caches
-- ============================================================================
local ResumeServerReads
do
    -- Earliest deadline at the tail. Idle frames only inspect one entry.
    local jobs, byTag, deferred = {}, {}, {}
    local jobFrame = CreateFrame("Frame")
    jobFrame:Hide()

    local function Enqueue(job)
        local i = #jobs
        while i > 0 and jobs[i].t <= job.t do i = i - 1 end
        table.insert(jobs, i + 1, job)
        if #jobs == 1 then jobFrame:Show() end
    end

    local function RemoveTagged(tag)
        local job = byTag[tag]
        if not job then return end
        byTag[tag] = nil
        local queue = job.deferred and deferred or jobs
        for i = #queue, 1, -1 do
            if queue[i] == job then
                table.remove(queue, i)
                return
            end
        end
        -- Already in this frame's batch. Dispatch checks identity before calling.
    end

    jobFrame:SetScript("OnUpdate", function(self)
        local now = GetTime()
        if #jobs == 0 or jobs[#jobs].t > now then return end
        local due = {}
        repeat
            due[#due + 1] = table.remove(jobs)
        until #jobs == 0 or jobs[#jobs].t > now
        if #jobs == 0 then self:Hide() end

        for _, job in ipairs(due) do
            if not job.tag or byTag[job.tag] == job then
                if job.serverRead and AP.IsCombatLocked() then
                    job.deferred = true
                    deferred[#deferred + 1] = job
                else
                    if job.tag then byTag[job.tag] = nil end
                    local ok, err = pcall(job.f)
                    if not ok and geterrorhandler then geterrorhandler()(err) end
                end
            end
        end
    end)

    local function Schedule(delay, fn, tag, serverRead)
        if type(fn) ~= "function" then return end
        local job = { t = GetTime() + (tonumber(delay) or 0), f = fn, tag = tag, serverRead = serverRead }
        if tag then
            RemoveTagged(tag)
            byTag[tag] = job
        end
        Enqueue(job)
    end

    function AP.After(delay, fn, tag)
        Schedule(delay, fn, tag, false)
    end

    -- For refreshes that read live state. A continuous event stream must
    -- not push the first pending refresh further into the future.
    function AP.AfterOnce(delay, fn, tag)
        if tag and byTag[tag] then return end
        Schedule(delay, fn, tag, false)
    end

    function AP.AfterServerRead(delay, fn, tag)
        Schedule(delay, fn, tag, true)
    end

    function AP.Cancel(tag)
        if not tag or not byTag[tag] then return end
        RemoveTagged(tag)
        if #jobs == 0 then jobFrame:Hide() end
    end

    function ResumeServerReads()
        if #deferred == 0 then return end
        local deadline = GetTime() + 0.1
        for _, job in ipairs(deferred) do
            job.t, job.deferred = deadline, nil
            Enqueue(job)
        end
        deferred = {}
    end

    local raiseQueue = {}
    local raiseDriver = CreateFrame("Frame")
    raiseDriver:Hide()
    raiseDriver:SetScript("OnUpdate", function(self)
        self:Hide()
        for fr in pairs(raiseQueue) do
            raiseQueue[fr] = nil
            if fr and fr:IsShown() and type(fr.Raise) == "function" then
                pcall(fr.Raise, fr)
            end
        end
    end)

    function AP.RaiseFrameFront(fr)
        if not fr then return end
        if type(fr.Raise) == "function" then pcall(fr.Raise, fr) end
        raiseQueue[fr] = true
        raiseDriver:Show()
    end

    function AP.Utf8CharLen(b)
        if not b then return 1 end
        if b >= 240 then return 4
        elseif b >= 224 then return 3
        elseif b >= 192 then return 2 end
        return 1
    end

    function AP.Utf8CharCount(s)
        if not s or s == "" then return 0 end
        local n, i, len = 0, 1, #s
        while i <= len do
            local cl = AP.Utf8CharLen(s:byte(i))
            n = n + 1
            i = i + cl
        end
        return n
    end

    function AP.Utf8SubBytes(str, maxBytes)
        if not str or #str <= maxBytes then return str or "" end
        local res = {}
        local i, len, used = 1, #str, 0
        while i <= len do
            local charLen = AP.Utf8CharLen(str:byte(i))
            if i + charLen - 1 > len or used + charLen > maxBytes then break end
            table.insert(res, str:sub(i, i + charLen - 1))
            used = used + charLen
            i = i + charLen
        end
        return table.concat(res)
    end

    function AP.Utf8CropChars(str, maxChars)
        str = tostring(str or "")
        if str == "" then return "" end
        maxChars = tonumber(maxChars) or 24
        local total, cutByte = 0, #str
        local limit = (maxChars > 3) and (maxChars - 2) or maxChars
        local i, len = 1, #str
        while i <= len do
            local charLen = AP.Utf8CharLen(str:byte(i))
            if i + charLen - 1 > len then break end
            total = total + 1
            if total == limit then cutByte = i + charLen - 1 end
            i = i + charLen
        end
        if total <= maxChars then return str end
        if limit <= 0 then return ".." end
        return str:sub(1, cutByte) .. ".."
    end

    local callbacks = {}
    function AP:RegisterCallback(event, fn)
        if not event or type(fn) ~= "function" then return end
        -- Copy on subscription changes. Fire can iterate a stable snapshot without allocating.
    local list = callbacks[event]
    if list then
        for _, registered in ipairs(list) do
            if registered == fn then return end
        end
    end
    local nextList = list and { unpack(list) } or {}
    nextList[#nextList + 1] = fn
    callbacks[event] = nextList
end

function AP:UnregisterCallback(event, fn)
    local list = event and callbacks[event]
    if not list then return end
    for i, registered in ipairs(list) do
        if registered == fn then
            local nextList = { unpack(list) }
            table.remove(nextList, i)
            callbacks[event] = #nextList > 0 and nextList or nil
            return
        end
    end
end

function AP:Fire(event, a1, a2, a3)
        local list = callbacks[event]
        if not list then return end
        for _, fn in ipairs(list) do
            pcall(fn, event, a1, a2, a3)
        end
    end

    local zoneCache = {}
    local statusCache = {}
    local absorbCache = {}
    local clsScanCache = {}
    local heavyQuestCache = {}
    local itemMetaCache = {}
    local sourceCache = {}
    local noReqCache = nil

    -- The native addon may create an empty set and populate it later, without
    -- an intervening addon event. Check identity/readiness at scan boundaries.
    local nativeSet, nativeReady, serverReady
    local function observeProgress()
        local set = rawget(_G, "CustomAttuneAbsorbedSet")
        local ready = type(set) == "table" and next(set) ~= nil
        local loaded = AP.serverAttuneLoaded == true
        local changed = nativeSet ~= set or nativeReady ~= ready or serverReady ~= loaded
        nativeSet, nativeReady, serverReady = set, ready, loaded
        return changed
    end
    observeProgress()

    function AP:IsAttuneReady()
        if observeProgress() then AP:InvalidateCaches(true) end
        return nativeReady or serverReady
    end

    function AP:InvalidateCaches(zoneOnly)
        observeProgress()
        zoneCache = {}
        statusCache = {}
        noReqCache = nil
        AP._zoneEpoch = (AP._zoneEpoch or 1) + 1
        AP._dataEpoch = (AP._dataEpoch or 1) + 1
        AP._ownedEpoch = (AP._ownedEpoch or 1) + 1
        if not zoneOnly then
            for k in pairs(itemMetaCache) do itemMetaCache[k] = nil end
            AP._mem.itemMetaCache = itemMetaCache
            absorbCache = {}
            clsScanCache = {}
            heavyQuestCache = {}
            for k in pairs(sourceCache) do sourceCache[k] = nil end
            AP._mem.sourceCache = sourceCache
        end
    end

    function AP:InvalidateZoneCache(zoneId)
        AP._zoneEpoch = (AP._zoneEpoch or 1) + 1
        AP._dataEpoch = (AP._dataEpoch or 1) + 1
        if not zoneId then
            zoneCache = {}
            return
        end
        local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneId]) or zoneId
        local prefix = tostring(topId) .. ":"
        local plen = #prefix
        for k in pairs(zoneCache) do
            if k:sub(1, plen) == prefix then
                zoneCache[k] = nil
            end
        end
    end

    function AP:InvalidateItemStatus(eid)
        AP._dataEpoch = (AP._dataEpoch or 1) + 1
        AP._ownedEpoch = (AP._ownedEpoch or 1) + 1
        if eid then
            statusCache[eid] = nil
        else
            statusCache = {}
        end
    end

    function AP.FormatChance(ch)
        ch = tonumber(ch) or 0
        if ch <= 0 then return nil end
        local pc = ch / 100
        if pc >= 1 then
            return string.format("%.1f%%", pc)
        end
        return string.format("%.2f%%", pc)
    end

    AP._mem = {
        zoneCache = function() return zoneCache end,
        setZoneCache = function(k, v) zoneCache[k] = v end,
        statusCache = function() return statusCache end,
        absorbCache = function() return absorbCache end,
        clsScanCache = function() return clsScanCache end,
        heavyQuestCache = function() return heavyQuestCache end,
        itemMetaCache = itemMetaCache,
        sourceCache = sourceCache,
        getNoReqCache = function() return noReqCache end,
        setNoReqCache = function(v) noReqCache = v end,
    }

    function AP.ExtractItemId(linkOrId)
        if type(linkOrId) == "number" then return linkOrId end
        if type(linkOrId) == "string" then
            return tonumber(linkOrId:match("item:(%d+)") or linkOrId:match("^(%d+)$"))
        end
        return nil
    end

    function AP.ExtractSuffixFactor(link)
        if type(link) ~= "string" then return 0 end
        return tonumber(link:match("item:%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d+:(%-?%d+)")) or 0
    end

    function AP.ExtractSuffix(link)
        if type(link) ~= "string" then return 0 end
        return tonumber(link:match("item:%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:(%-?%d+)")) or 0
    end

    do
        local CYR_LOWER = {
            ["А"]="а",["Б"]="б",["В"]="в",["Г"]="г",["Д"]="д",["Е"]="е",["Ё"]="ё",
            ["Ж"]="ж",["З"]="з",["И"]="и",["Й"]="й",["К"]="к",["Л"]="л",["М"]="м",["Н"]="н",
            ["О"]="о",["П"]="п",["Р"]="р",["С"]="с",["Т"]="т",["У"]="у",["Ф"]="ф",["Х"]="х",
            ["Ц"]="ц",["Ч"]="ч",["Ш"]="ш",["Щ"]="щ",["Ъ"]="ъ",["Ы"]="ы",["Ь"]="ь",["Э"]="э",
            ["Ю"]="ю",["Я"]="я",
        }

        -- Preserve punctuation, decimals and ё in tooltips. Search keys below
        -- intentionally fold ё into е and remove punctuation.
        local function LowerLetter(ch)
            if #ch == 1 and ch:byte() < 128 then return string.char(ch:byte() + 32) end
            return CYR_LOWER[ch] or ch
        end

        function AP.LowerText(s)
            if type(s) ~= "string" then return "" end
            s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")
            return (s:gsub("[A-Z\208\209][\128-\191]*", LowerLetter))
        end

        function AP.Norm(s)
            s = AP.LowerText(s):gsub("ё", "е")
            s = s:gsub("«", " "):gsub("»", " ")
            s = s:gsub("[\"'`.,:;!?%(%)%[%]]+", " ")
            s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
            return s
        end

        function AP.NormWords(s)
            local n = AP.Norm(s)
            if n == "" then return "" end
            return n:gsub("[%-'/]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
        end

        AP.DEFAULT_SETTINGS = {
            showMinimap = true,
            minimapAngle = 225,
            showPrimeHub = true,
            showAuctionUI = true,
            showEJOverlay = true,
            showEJBadges = true,
            tradeAlert = true,
            wedAuto = true,
            onlyUnlocked = false,
            excludeHeavyQuests = true,
            excludeGreen = false,
            autoWarmStats = true,
            talorianMode = "auto",
            topMode = "new",
            scope = "hero",
            eraFilter = "All",
            kindFilter = "All",
            sortBy = "default",
            ejOverlaySide = "RIGHT",
            ejDocked = true,
            aucDocked = true,
            aucFrameOpen = true,
            aucMaxPriceGold = 250,
            aucMaxPerStatGold = 0,
            aucReserveGold = 500,
            aucBuyNew = true,
            aucBuyForge = true,
            aucBuyToTitan = false,
            aucBuyRecipes = false,
            aucSkipOwned = true,
            aucSortBy = "gps",
            ibAutoEquip = false,
            ibUseAAMask = false,
            ibEquipInCombat = true,
            ibEquipOrder = "sync",
            ibEquipFromBags = true,
            ibAutoPut = false,
            ibAutoPutMode = "unabsorbed",
            ibPutKeepSets = true,
            valdrisMaxTier = 3,
            valdrisSort = "default",
            valdrisDelaySec = 0,
            valdrisAutoOpen = false,
            valdrisIncludeEquipped = false,
            valdrisIncludeBank = true,
            uiOnboardingDone = false,
            showValdrisBar = true,
            blkHeaderLinks = true,
            blkTabSummary = true,
            blkTabBags = true,
            blkTabSets = true,
            blkTabServer = true,
            blkSumCatalog = true,
            blkSumGiftsDust = true,
            blkSumParagonAuto = true,
            blkSumStats = true,
            blkBagsActions = true,
            blkSrvAuto = true,
            blkSrvBanks = true,
            blkSrvBosses = true,
        }

        AP.UI_BLOCK_DEFS = {
            {
                key = "blkHeaderLinks",
                title = "Быстрые кнопки в шапке окна",
                desc = "Кнопки «Талориан», «Атлас», «Путеводитель» и «Вехи» в правом верхнем углу окна. Уберите для более чистой шапки.",
                default = true,
            },
            {
                key = "blkTabSummary",
                title = "Вкладка «Обзор и Дары»",
                desc = "Общий прогресс коллекции аккаунта и персонажа, награды за вехи, активный дар дня, запасы пыли и суммарные бонусы статов.",
                default = true,
            },
            {
                key = "blkTabBags",
                title = "Вкладка «Сумки и Ковка»",
                desc = "Список непоглощенных и недокованных вещей в сумках, банке, Сборщике, Банке вещей и гильдбанке, а также черный список.",
                default = true,
            },
            {
                key = "blkTabSets",
                title = "Вкладка «Сеты T9 / T10»",
                desc = "Наглядная таблица классовых комплектов T9 и T10: сразу видно, какие части уже поглощены, а какие осталось доковать.",
                default = true,
            },
            {
                key = "blkTabServer",
                title = "Вкладка «События и Боссы»",
                desc = "Настройка автоматики (автонадевание, автопродажа дублей, автосклад), расщепление, сундук M+ и таймеры мировых боссов.",
                default = true,
            },
            {
                key = "blkSumCatalog",
                title = "Обзор: Прогресс, Вехи и Талориан",
                desc = "Сколько вещей освоено в коллекции, сколько наград за вехи можно забрать прямо сейчас и статус связи со спутником.",
                default = true,
            },
            {
                key = "blkSumGiftsDust",
                title = "Обзор: Бонус дня, Опыт и Пыль",
                desc = "Текущий дар дня, ваши текущие множители опыта поглощения и Paragon, а также вся накопленная пыль, сундуки и эмблемы.",
                default = true,
            },
            {
                key = "blkSumParagonAuto",
                title = "Обзор: Доп. уровень, Спек и Помощники",
                desc = "Текущий уровень Paragon, активная специализация, статус автопоглощения, автопродажи и еженедельного сундука M+.",
                default = true,
            },
            {
                key = "blkSumStats",
                title = "Обзор: Бонус статов от поглощения",
                desc = "Итоговая таблица характеристик (Сила, Сила заклинаний, Крит, Скорость и т.д.), которые уже дает коллекция.",
                default = true,
            },
            {
                key = "blkBagsActions",
                title = "Сумки: Нижняя панель действий",
                desc = "Быстрые кнопки внизу вкладки «Сумки и Ковка» для продажи освоенных вещей, разбора лишнего лута и переключения автоматики.",
                default = true,
            },
            {
                key = "blkSrvAuto",
                title = "События: Автопоглощение и Автопродажа",
                desc = "Выбор слотов и качества вещей для автонадевания, правила автопродажи лишних дубликатов и автосклад в Банк вещей.",
                default = true,
            },
            {
                key = "blkSrvBanks",
                title = "События: Хранилища, Расщепление и M+",
                desc = "Состояние Банка вещей и Банка ресурсов, прогресс расщепления, разбор дублей и лучшая награда сундука Ключей M+.",
                default = true,
            },
            {
                key = "blkSrvBosses",
                title = "События: Таймеры мировых боссов",
                desc = "Список мировых боссов и оставшееся время до их следующего возрождения.",
                default = true,
            },
            {
                key = "showValdrisBar",
                title = "Панель помощника у Вальдриса",
                desc = "Удобная панель сверху в окне улучшения вещей: список предметов с иконками, порядок ковки и кнопка автоулучшения.",
                default = true,
            },
            {
                key = "showAuctionUI",
                title = "Подсказки на аукционе",
                desc = "Кнопка и боковое окно на аукционе с подсветкой выгодных лотов, которых еще нет в коллекции или до 90% ковки.",
                default = true,
            },
            {
                key = "showEJOverlay",
                title = "Боковая панель в Путеводителе",
                desc = "Компактное окно рядом с Путеводителем по приключениям: сводка подземелья, вещи в сумках и выбор цели Талориана.",
                default = true,
            },
            {
                key = "showEJBadges",
                title = "Отметки добычи в Путеводителе",
                desc = "Цветные значки прогресса поглощения и ковки прямо на строках добычи у боссов в Путеводителе.",
                default = true,
            },
            {
                key = "tradeAlert",
                title = "Подсказки в чате при обмене",
                desc = "Показывает в чате при обмене (Trade), какие из предложенных вещей можно поглотить и сколько статов они добавят.",
                default = true,
            },
            {
                key = "showMinimap",
                title = "Значок у миникарты",
                desc = "Круглая иконка AttuneParser у миникарты для быстрого входа (окно всегда открывается командой /ap).",
                default = true,
            },
            {
                key = "showPrimeHub",
                title = "Плитка в меню WoW Prime (/hub)",
                desc = "Красивая плитка AttuneParser в общем центре управления аддонами WoW Prime.",
                default = true,
            },
        }

        function AP:IsBlockEnabled(key)
            return self:GetSetting(key) ~= false
        end

        function AP:SetBlockEnabled(key, val)
            return self:SetSetting(key, val and true or false)
        end

        function AP:ApplyUIBlockPreset(preset)
            local presets = {
                full = {},
                minimal = {
                    blkHeaderLinks = false,
                    blkTabSummary = false,
                    blkTabBags = false,
                    blkTabSets = false,
                    blkTabServer = false,
                    blkSumCatalog = true,
                    blkSumGiftsDust = true,
                    blkSumParagonAuto = true,
                    blkSumStats = true,
                    blkBagsActions = false,
                    blkSrvAuto = true,
                    blkSrvBanks = true,
                    blkSrvBosses = true,
                    showValdrisBar = true,
                    showAuctionUI = true,
                    showEJOverlay = false,
                    showEJBadges = true,
                    tradeAlert = false,
                    showMinimap = true,
                    showPrimeHub = true,
                },
                farm = {
                    blkHeaderLinks = true,
                    blkTabSummary = true,
                    blkTabBags = true,
                    blkTabSets = false,
                    blkTabServer = true,
                    blkSumCatalog = true,
                    blkSumGiftsDust = true,
                    blkSumParagonAuto = false,
                    blkSumStats = false,
                    blkBagsActions = true,
                    blkSrvAuto = true,
                    blkSrvBanks = false,
                    blkSrvBosses = true,
                    showValdrisBar = true,
                    showAuctionUI = true,
                    showEJOverlay = true,
                    showEJBadges = true,
                    tradeAlert = true,
                    showMinimap = true,
                    showPrimeHub = true,
                },
            }
            local map = presets[preset] or {}
            for _, def in ipairs(AP.UI_BLOCK_DEFS) do
                local v = map[def.key]
                if v == nil then v = true end
                self:SetSetting(def.key, v)
            end
        end

        function AP:EnsureSettings()
            AttuneParserDB = AttuneParserDB or {}
            if type(AttuneParserDB.settings) ~= "table" then
                AttuneParserDB.settings = {}
            end
            local st = AttuneParserDB.settings
            for k, v in pairs(AP.DEFAULT_SETTINGS) do
                if st[k] == nil then
                    st[k] = v
                end
            end
            return st
        end

        function AP:GetSettings()
            return AP:EnsureSettings()
        end

        function AP:GetSetting(k)
            local st = AP:EnsureSettings()
            return st[k]
        end

        function AP:SetSetting(k, v)
            local st = AP:EnsureSettings()
            local old = st[k]
            st[k] = v
            if old ~= v then
                if k == "excludeHeavyQuests" or k == "excludeGreen" then
                    AP:InvalidateZoneCache(nil)
                end
                AP:Fire("SETTINGS_UPDATED", k, v)
                if k == "showPrimeHub" or k == "showMinimap" then
                    local ph = rawget(_G, "PrimeHub")
                    if ph and type(ph.Refresh) == "function" then
                        pcall(ph.Refresh, ph)
                    end
                end
            end
            return v
        end

        function AP:ResetAuctionPos()
            local st = AP:EnsureSettings()
            st.aucBtnPos = nil
            st.aucFramePos = nil
            st.aucDocked = true
            st.aucFrameOpen = true
            AP:Fire("SETTINGS_UPDATED", "aucBtnPos", nil)
        end

        function AP:GetLockedZonesMap()
            local locked = {}
            local byName = {}
            if type(GetNumSavedInstances) ~= "function" then return locked end
            local n = GetNumSavedInstances() or 0
            local zNameToId = AP._mem.normZoneLookup
            if not zNameToId then
                zNameToId = {}
                for zid, zMeta in pairs(AP.Data and AP.Data.Zones or {}) do
                    if zMeta.name then
                        local nz = AP.Norm(zMeta.name)
                        if nz ~= "" and not zNameToId[nz] then
                            zNameToId[nz] = zid
                        end
                    end
                end
                AP._mem.normZoneLookup = zNameToId
            end
            for i = 1, n do
                local instName, _, reset, _, isLocked = GetSavedInstanceInfo(i)
                if instName and (isLocked or (reset and reset > 0)) then
                    local nn = AP.Norm(instName)
                    if nn ~= "" then
                        byName[nn] = true
                        local matchedId = zNameToId[nn]
                        if matchedId then
                            locked[matchedId] = true
                        end
                    end
                end
            end
            for zid, zMeta in pairs(AP.Data and AP.Data.Zones or {}) do
                if zMeta.name and not locked[zid] then
                    local nz = AP.Norm(zMeta.name)
                    if nz ~= "" and byName[nz] then
                        locked[zid] = true
                    end
                end
            end
            return locked
        end

        function AP:IsZoneLocked(zoneId, zoneName)
            local locked = AP:GetLockedZonesMap()
            if zoneId and locked[zoneId] then return true end
            if zoneName and zoneName ~= "" then
                local zid = AP:FindZoneByName(zoneName)
                if zid and locked[zid] then return true end
            end
            return false
        end

        -- Both the standalone journal and TalorianTP use this order. Only
        -- the integrated view supplies ownedLabel. IDs break translated ties.
        local itemRank = { new = 1, forge = 2, done = 3 }
        function AP.CompareZoneItems(a, b)
            local ra, rb = itemRank[a.cat] or 9, itemRank[b.cat] or 9
            if ra ~= rb then return ra < rb end
            local ownedA, ownedB = not not a.ownedLabel, not not b.ownedLabel
            if ownedA ~= ownedB then return ownedA end
            if a.remainStats ~= b.remainStats then return a.remainStats > b.remainStats end
            if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end
            local na, nb = a.name or "", b.name or ""
            if na ~= nb then return na < nb end
            if a.id ~= b.id then return (a.id or 0) < (b.id or 0) end
            return (a.sfx or 0) < (b.sfx or 0)
        end

        function AP:ResolveZoneReference(ref, hint)
            local data, id = self.Data
            if type(ref) == "number" then
                id = (data and data.TopMap and data.TopMap[ref]) or ref
            elseif type(ref) == "string" and ref ~= "" then
                id, hint = self:FindZoneByName(ref), ref
            else
                return nil, nil
            end
            local zone = id and data and data.Zones and data.Zones[id]
            return id, (zone and zone.name) or hint
        end

        function AP:FindZoneByName(name, isRaidHint)
            if type(name) ~= "string" or name == "" then return nil, nil end
            local q = AP.Norm(name)
            if q == "" then return nil, nil end
            local zones = AP.Data and AP.Data.Zones or {}
            local bestId, bestMeta = nil, nil
            for zid, zMeta in pairs(zones) do
                if AP.Data.ZoneItems and AP.Data.ZoneItems[zid] and zMeta.name then
                    if AP.Norm(zMeta.name) == q then
                        if isRaidHint == nil or (zMeta.isRaid == isRaidHint) then
                            return zid, zMeta
                        end
                        bestId, bestMeta = zid, zMeta
                    end
                end
            end
            if bestId then return bestId, bestMeta end
            local bestScore = 9999
            for zid, zMeta in pairs(zones) do
                if AP.Data.ZoneItems and AP.Data.ZoneItems[zid] and zMeta.name then
                    local nz = AP.Norm(zMeta.name)
                    if nz ~= "" and (nz:find(q, 1, true) or q:find(nz, 1, true)) then
                        local score = math.abs(#nz - #q) + ((isRaidHint ~= nil and zMeta.isRaid ~= isRaidHint) and 500 or 0)
                        if score < bestScore then
                            bestScore = score
                            bestId, bestMeta = zid, zMeta
                        end
                    end
                end
            end
            return bestId, bestMeta
        end

        function AP:IsZoneInstance(zoneId)
            local eid = tonumber(zoneId)
            if not eid or eid <= 0 then return false end
            local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[eid]) or eid
            local zm = AP.Data and AP.Data.Zones and AP.Data.Zones[topId]
            if not zm then return false end
            return ((zm.exp and zm.exp > 0) or zm.isRaid == true or zm.cat == 5 or zm.cat == 6) and true or false
        end

        function AP:HasTalorianPet()
            if type(GetNumCompanions) == "function" and type(GetCompanionInfo) == "function" then
                local n = GetNumCompanions("CRITTER") or 0
                for i = 1, n do
                    local _, cName, cSpell, _, active = GetCompanionInfo("CRITTER", i)
                    if cSpell == 91200 or (cName and (cName:find("Талориан", 1, true) or cName:lower():find("talorian", 1, true))) then
                        return true, (active == 1 or active == true), i
                    end
                end
            end
            local b = AP._talorianBridge
            if b and type(b.HasPet) == "function" then
                local ok, hasP, isSum = pcall(b.HasPet)
                if ok then return hasP == true, isSum == true, nil end
            end
            return false, false, nil
        end

        function AP:RegisterTalorianBridge(bridge)
            AP._talorianBridge = bridge
            AP:Fire("TALORIAN_BRIDGE_UPDATED", bridge)
        end

        local function NotifyTalorianBridge()
            AP:Fire("TALORIAN_BRIDGE_UPDATED", AP._talorianBridge)
        end

        function AP.ScheduleTalorianBridgeUpdate()
            AP.AfterOnce(0.4, NotifyTalorianBridge, "ap_comp_upd")
        end

        function AP:GetTalorianStatus()
            local bridgeLoaded = (AP._talorianBridge ~= nil) or (type(rawget(_G, "TalorianTP")) == "table")
            local ttpDb = rawget(_G, "TalorianTP_DB")
            local ttpEnabled = not (type(ttpDb) == "table" and ttpDb.enabled == false)
            local modeOff = (AP:GetSetting("talorianMode") == "off")
            local active = AP:IsTalorianBridgeActive()
            return bridgeLoaded, ttpEnabled, active, modeOff
        end

        function AP:IsTalorianBridgeActive()
            if AP:GetSetting("talorianMode") == "off" then return false end
            local b = AP._talorianBridge
            if b then
                if type(b.IsAvailable) == "function" then
                    local ok, avail = pcall(b.IsAvailable)
                    if ok then return avail == true end
                end
                return AP:HasTalorianPet()
            end
            local ttp = rawget(_G, "TalorianTP")
            if type(ttp) == "table" and (not _G.TalorianTP_DB or _G.TalorianTP_DB.enabled ~= false) then
                return AP:HasTalorianPet()
            end
            return false
        end

        function AP:SelectZoneInTalorian(zoneId, zoneName)
            if not AP:IsTalorianBridgeActive() then return false end
            local b = AP._talorianBridge
            if b and type(b.SelectZone) == "function" then
                local ok, res = pcall(b.SelectZone, zoneId, zoneName)
                return ok and (res ~= false)
            end
            return false
        end

        function AP:OpenTalorianUI()
            local b = AP._talorianBridge
            if b and type(b.OpenUI) == "function" then
                local ok, r1, r2 = pcall(b.OpenUI)
                if type(AP.RaiseFrameFront) == "function" then
                    AP.RaiseFrameFront(rawget(_G, "TalorianMainFrame"))
                end
                return ok, r1, r2
            end
            local ttp = rawget(_G, "TalorianTP")
            if type(ttp) == "table" and type(ttp.OpenUI) == "function" then
                local ok, r1 = pcall(ttp.OpenUI, ttp)
                if type(AP.RaiseFrameFront) == "function" then
                    AP.RaiseFrameFront(rawget(_G, "TalorianMainFrame"))
                end
                return ok, r1
            end
            if SlashCmdList and type(SlashCmdList["TALORIANTP"]) == "function" then
                local ok = pcall(SlashCmdList["TALORIANTP"], "show")
                if type(AP.RaiseFrameFront) == "function" then
                    AP.RaiseFrameFront(rawget(_G, "TalorianMainFrame"))
                end
                return ok
            end
            return false
        end

        function AP:OpenAtlas()
            local fn = rawget(_G, "AttuneAtlas_Toggle")
            if type(fn) == "function" then
                pcall(fn)
                local af = rawget(_G, "AttuneAtlasFrame")
                if af and af:IsShown() and type(AP.RaiseFrameFront) == "function" then
                    AP.RaiseFrameFront(af)
                end
                return true
            end
            return false
        end
    end

    do
        local QHEX_FALLBACK = {
            [0] = "9d9d9d", [1] = "ffffff", [2] = "1eff00",
            [3] = "0070dd", [4] = "a335ee", [5] = "ff8000", [6] = "e6cc80",
        }
        local STAT_SHORT = {
            [3] = "Ловкость", [4] = "Сила", [5] = "Интеллект", [6] = "Дух", [7] = "Выносливость",
            [12] = "Защита", [13] = "Уклонение", [14] = "Парирование", [15] = "Блок",
            [31] = "Меткость", [32] = "Крит", [35] = "Устойчивость", [36] = "Скорость",
            [37] = "Мастерство", [38] = "АП", [43] = "МР5", [44] = "РПБ", [45] = "СПД",
            [46] = "ХП5", [47] = "Проник. способн.", [48] = "Показ. блока",
        }

        function AP:GetItemHyperlink(itemId, sfxOrLink, nameHint, qualHint)
            if type(sfxOrLink) == "string" and sfxOrLink:find("|Hitem:%d+", 1, false) then
                return sfxOrLink, sfxOrLink:match("|H(item:[^|]+)|h")
            end
            local eid = AP.ExtractItemId(itemId)
            if not eid then return nil, nil end
            local sfx = (type(sfxOrLink) == "string") and AP.ExtractSuffix(sfxOrLink) or (tonumber(sfxOrLink) or 0)
            local rawItemStr
            if type(sfxOrLink) == "string" and sfxOrLink:match("^item:%d+") then
                local parts = { strsplit(":", sfxOrLink) }
                for i = 2, 9 do
                    if not parts[i] or parts[i] == "" then parts[i] = "0" end
                end
                local uidN = tonumber(parts[9]) or 0
                if sfx < 0 and uidN == 0 and type(AP.EstimateRandomSuffixFactor) == "function" then
                    local rec0 = AP.ParseItemRecord and AP.ParseItemRecord(eid) or nil
                    local giQ, giIlvl, giEq
                    if type(GetItemInfo) == "function" then
                        local _, _, q, il, _, _, _, _, eq = GetItemInfo(eid)
                        giQ, giIlvl, giEq = q, il, eq
                    end
                    parts[9] = tostring(AP.EstimateRandomSuffixFactor(
                        (giIlvl and giIlvl > 0 and giIlvl) or (rec0 and rec0.ilvl) or 0,
                        (giQ and giQ > 0 and giQ) or (rec0 and rec0.quality) or 2,
                        (giEq and giEq ~= "" and giEq) or (rec0 and rec0.inv)
                    ))
                end
                rawItemStr = table.concat(parts, ":")
            else
                local uidOut = 0
                if sfx < 0 and type(AP.EstimateRandomSuffixFactor) == "function" then
                    local rec0 = AP.ParseItemRecord and AP.ParseItemRecord(eid) or nil
                    local giQ, giIlvl, giEq
                    if type(GetItemInfo) == "function" then
                        local _, _, q, il, _, _, _, _, eq = GetItemInfo(eid)
                        giQ, giIlvl, giEq = q, il, eq
                    end
                    uidOut = AP.EstimateRandomSuffixFactor(
                        (giIlvl and giIlvl > 0 and giIlvl) or (rec0 and rec0.ilvl) or 0,
                        (giQ and giQ > 0 and giQ) or (rec0 and rec0.quality) or 2,
                        (giEq and giEq ~= "" and giEq) or (rec0 and rec0.inv)
                    )
                end
                rawItemStr = "item:" .. eid .. ":0:0:0:0:0:" .. tostring(sfx) .. ":" .. tostring(uidOut)
            end

            local gName, gLink, gQual = GetItemInfo(rawItemStr)
            if (not gLink) and sfx == 0 then
                gName, gLink, gQual = GetItemInfo(eid)
            end
            if type(gLink) == "string" and gLink:find("|Hitem:%d+", 1, false) then
                return gLink, rawItemStr
            end

            local rec = AP.ParseItemRecord and AP.ParseItemRecord(eid) or nil
            local nm = gName or nameHint or (rec and rec.name) or ("Предмет #" .. eid)
            local q = tonumber(gQual or qualHint or (rec and rec.quality)) or 2
            local qHex = QHEX_FALLBACK[q] or "ffffff"
            if type(GetItemQualityColor) == "function" then
                local _, _, _, cCode = GetItemQualityColor(q)
                if type(cCode) == "string" then
                    local h6 = cCode:match("|cff(%x%x%x%x%x%x)")
                    if h6 then qHex = h6 end
                end
            end
            local built = string.format("|cff%s|H%s|h[%s]|h|r", qHex, rawItemStr, nm)
            return built, rawItemStr
        end

        function AP:InsertItemLink(itemId, sfxOrLink, nameHint, qualHint)
            local fullLink = AP:GetItemHyperlink(itemId, sfxOrLink, nameHint, qualHint)
            if not fullLink then return false end
            if IsControlKeyDown() and type(DressUpItemLink) == "function" then
                pcall(DressUpItemLink, fullLink)
                local function RaiseDressUp()
                    local df = rawget(_G, "DressUpFrame")
                    if df and df:IsShown() then
                        if df.GetFrameStrata and df.SetFrameStrata and df:GetFrameStrata() == "MEDIUM" then
                            pcall(df.SetFrameStrata, df, "HIGH")
                        end
                        pcall(df.Raise, df)
                    end
                end
                RaiseDressUp()
                AP.After(0.02, RaiseDressUp, "ap_dressup_raise")
                return true
            end
            if type(ChatEdit_InsertLink) == "function" and ChatEdit_InsertLink(fullLink) then
                return true
            end
            if type(ChatFrame_OpenChat) == "function" then
                ChatFrame_OpenChat("")
                if type(ChatEdit_InsertLink) == "function" then
                    ChatEdit_InsertLink(fullLink)
                end
                return true
            end
            return false
        end

        -- Avoid a database lookup for each row the cursor crosses. A redraw of
        -- the same tooltip must not keep pushing the deadline into the future.
        local pendingTooltip = {}
        function AP:ScheduleTooltipRead(tt, kind, id)
            id = tonumber(id)
            if not tt or not id then return end
            local owner = type(tt.GetOwner) == "function" and tt:GetOwner()
            local prev = pendingTooltip[tt]
            if prev and prev.id == id and prev.kind == kind and prev.owner == owner then return end
            local job = { id = id, kind = kind, owner = owner }
            pendingTooltip[tt] = job
            AP.AfterServerRead(0.20, function()
                if pendingTooltip[tt] ~= job then return end
                pendingTooltip[tt] = nil
                if type(tt.IsShown) == "function" and not tt:IsShown() then return end
                if owner and tt:GetOwner() ~= owner then return end
                if kind == "zone" then
                    AP:RequestZoneSync(id)
                elseif kind == "item" then
                    if type(tt.GetItem) == "function" then
                        local _, link = tt:GetItem()
                        if link and AP.ExtractItemId(link) ~= id then return end
                    end
                    if not AP.serverItemSources[id] then AP:RequestItemSources(id) end
                end
            end, tt)
        end

        function AP:AppendSourcesLines(tt, itemId, maxLines)
            if not tt or not itemId then return end
            local src = AP:GetItemSources(itemId)
            if src and not src.hasServerSources then
                AP:ScheduleTooltipRead(tt, "item", AP.ExtractItemId(itemId))
            else
                pendingTooltip[tt] = nil
            end
            if not src or not src.list or #src.list == 0 then
                if src and src.hasServerSources == false then
                    tt:AddLine("|cff94a3b8Источники подгружаются с сервера...|r", 1, 1, 1)
                end
                return
            end
            tt:AddLine("|cffffd200Источники (" .. (src.hasServerSources and "сервер" or "база") .. "):|r", 1, 1, 1)
            local shown = 0
            local limit = maxLines or 5
            for _, sc in ipairs(src.list) do
                if shown >= limit then
                    tt:AddLine(string.format("  |cff94a3b8... и еще %d источник(ов)|r", #src.list - shown), 1, 1, 1)
                    break
                end
                local sType = (AP.SOURCE_TYPES and AP.SOURCE_TYPES[sc.st]) or "?"
                local zPart = (sc.zoneName and sc.zoneName ~= "") and (" |cffb0a080(" .. sc.zoneName .. ")|r") or ""
                if sc.st == 4 then
                    local qTag = sc.qDone and "|cff40ff40[Вып]|r " or "|cffffd200[Квест]|r "
                    local chStr = (sc.qlen and sc.qlen > 1) and string.format(" [цеп. %d]", sc.qlen) or ""
                    local gNm = sc.qGiver or sc.giver or sc.qStartGiver
                    local gStr = (gNm and gNm ~= "") and (" - от: " .. gNm) or ""
                    tt:AddLine("  " .. qTag .. (sc.name or ("Задание #" .. tostring(sc.smp))) .. chStr .. gStr .. zPart, 0.92, 0.90, 0.85, true)
                    if sc.chainNames and #sc.chainNames > 1 then
                        local chList = {}
                        for ci, cn in ipairs(sc.chainNames) do
                            if ci <= 4 then table.insert(chList, cn) end
                        end
                        if #sc.chainNames > 4 then table.insert(chList, "...") end
                        tt:AddLine("    |cffb0a080Цепочка: " .. table.concat(chList, " -> ") .. "|r", 1, 1, 1, true)
                    end
                else
                    local ch = (sc.chance and sc.chance > 0 and AP.FormatChance) and (" (" .. AP.FormatChance(sc.chance) .. ")") or ""
                    local nm = (sc.name and sc.name ~= "") and sc.name or ((sc.smp or 0) == 0 and "Боссы / сундуки инста" or "?")
                    tt:AddLine("  |cffd8c8a8[" .. sType .. "]|r " .. nm .. zPart .. ch, 0.92, 0.90, 0.85, true)
                end
                shown = shown + 1
            end
        end

        function AP:BuildItemTooltip(tt, itemId, opts)
            if not tt or not itemId then return end
            opts = opts or {}
            local eid = AP.ExtractItemId(itemId)
            if not eid then return end
            local sfx = (type(opts.sfxOrLink or opts.link) == "string") and AP.ExtractSuffix(opts.sfxOrLink or opts.link) or (tonumber(opts.sfx) or 0)
            local fullLink, rawItemStr = AP:GetItemHyperlink(eid, opts.link or sfx, opts.name, opts.quality)
            local info = AP:GetItemInfo(eid, opts.link or sfx)
            local nameStr = (info and info.name) or opts.name or ("Предмет #" .. eid)
            local q = (info and info.quality) or opts.quality or 2
            local qHex = QHEX_FALLBACK[q] or "ffffff"

            tt:ClearLines()
            local setOk = false
            local tipLink = rawItemStr or fullLink
            if tipLink then
                local isCachedTip = (type(GetItemInfo) == "function") and (GetItemInfo(tipLink) ~= nil or GetItemInfo(eid) ~= nil)
                local unsafeUncached = (not isCachedTip) and (
                    AP.IsInCombat()
                    or (IsInInstance and select(1, IsInInstance()))
                    or (type(AP.IsStoreCacheBusy) == "function" and AP:IsStoreCacheBusy())
                )
                if not unsafeUncached then
                    setOk = pcall(tt.SetHyperlink, tt, tipLink)
                end
            end
            if (not setOk) or (tt:NumLines() <= 1) then
                tt:ClearLines()
                tt:AddLine("|cff" .. qHex .. nameStr .. "|r")
                if info then
                    tt:AddLine(string.format("Предмет #%d | Уровень предмета: %d%s",
                        eid, info.ilvl or 0, (info.reqLvl and info.reqLvl > 0) and (" | Треб. ур: " .. info.reqLvl) or ""), 0.85, 0.85, 0.85)
                    if (info.coreStatsSum or 0) > 0 then
                        local sParts = {}
                        for sid, sv in pairs(info.stats or {}) do
                            if sv > 0 and sid ~= 1 and sid ~= 1000 then
                                table.insert(sParts, (STAT_SHORT[sid] or ("#" .. sid)) .. " +" .. sv)
                            end
                        end
                        if #sParts > 0 then
                            tt:AddLine("Статы: " .. table.concat(sParts, ", "), 0.35, 1, 0.45, true)
                        end
                    end
                end
                tt:AddLine("|cff94a3b8Предмет еще загружается в кэш игры...|r", 1, 1, 1)
            end

            tt:AddLine(" ")
            tt:AddLine("|cff38bdf8-- AttuneParser: Поглощение --|r", 1, 1, 1)

            local zid = opts.zoneId or (info and (info.resolvedZone or info.primaryZone))
            local zName = (zid and zid > 0 and AP.Data and AP.Data.Zones and AP.Data.Zones[zid] and AP.Data.Zones[zid].name) or nil
            local isInstZone = (zid and zid > 0 and AP.IsZoneInstance) and AP:IsZoneInstance(zid) or false
            local diffLbl = (isInstZone and AP.GetItemDiffTag) and AP:GetItemDiffTag(eid, zid, opts.diffMask, true) or ""
            local metaParts = {}
            if diffLbl ~= "" then table.insert(metaParts, "|cffffd200" .. diffLbl .. "|r") end
            if zName and zName ~= "" then table.insert(metaParts, zName) end
            if info and (info.ilvl or 0) > 0 then table.insert(metaParts, "ilvl " .. info.ilvl) end
            if #metaParts > 0 then
                local locPrefix = isInstZone and "Инст: " or "Локация: "
                tt:AddLine(locPrefix .. table.concat(metaParts, " | "), 0.9, 0.9, 0.9)
            end

            if info then
                if info.noAttune then
                    tt:AddLine("Поглощение: |cff94a3b8не подлежит поглощению|r", 1, 1, 1)
                elseif info.isCompleted then
                    tt:AddLine(string.format("Прогресс: |cff40ff40Завершено (%s, %d%%)|r", info.doneTierName or "Титан", info.curPct or 90), 1, 1, 1)
                elseif info.isNew then
                    tt:AddDoubleLine(
                        "Статус: |cff40ff40Новый (0%)|r",
                        string.format("+%d%% сразу (+%d) | До 90%%: |cffffd200+%d стат|r",
                            info.newBasePct or 20, info.immediateNewStats or 0, info.fullMaxStats or 0),
                        0.9, 0.9, 0.9, 1, 1, 1
                    )
                else
                    local nxPct = (info.curPct or 0) + (info.nextStepPct or 0)
                    local nxName = (info.nextTier and AP.TIER_NAMES and AP.TIER_NAMES[info.nextTier]) or "след."
                    tt:AddDoubleLine(
                        string.format("Ковка: |cffffd200%s (%d%%)|r", info.doneTierName or "?", info.curPct or 0),
                        string.format("-> %s (%d%%): |cff40ff40+%d|r | До 90%%: |cffffd200+%d|r",
                            nxName, nxPct, info.nextStepStats or 0, info.remainStats or 0),
                        0.9, 0.9, 0.9, 1, 1, 1
                    )
                end

                if (info.ipXp or 0) > 0 and (info.ipNeed or 0) > 0 then
                    local ipPct = math.floor((info.ipXp / info.ipNeed) * 100 + 0.5)
                    tt:AddLine(string.format("Закалка сейчас: |cff38bdf8%d / %d XP (%d%%)|r", info.ipXp, info.ipNeed, ipPct), 1, 1, 1)
                end

                if not info.usableOnHero then
                    if info.absorbableOnAccount then
                        tt:AddLine("Персонаж: |cff38bdf8только для твинков на аккаунте|r", 1, 1, 1)
                    elseif info.cantReason then
                        tt:AddLine("Персонаж: |cffff6060недоступно (" .. tostring(info.cantReason) .. ")|r", 1, 1, 1)
                    end
                end
            end

            if opts.extraLine and opts.extraLine ~= "" then
                tt:AddLine(opts.extraLine, 0.4, 1, 0.55)
            end
            if AP:IsItemBlacklisted(eid, opts.tier) then
                tt:AddLine("|cffff5050В черном списке автопродажи!|r", 1, 1, 1)
            end

            local g = AP.GetActiveDailyGift and AP:GetActiveDailyGift(false) or nil
            if g and g.isThursday and info and info.sources then
                for _, sc in ipairs(info.sources) do
                    if sc.st == 3 then
                        tt:AddLine("|cff40ff40Дар Четверга: 100% возврат цены торговцу!|r", 1, 1, 1)
                        break
                    end
                end
            end

            if opts.showSources ~= false then
                AP:AppendSourcesLines(tt, eid, opts.maxSources or 5)
            end

            local hint = opts.hint or "|cff94a3b8Shift+ЛКМ: ссылка в чат | Ctrl+ЛКМ: примерить|r"
            tt:AddLine(" ")
            tt:AddLine(hint, 1, 1, 1)
        end
    end
end

-- ============================================================================
-- Module 2: Item Decoder, Runtime Stat Scanner & Class/Faction Compatibility
-- ============================================================================
do
    local ITEM_MOD_WHITELIST = {
        ITEM_MOD_STRENGTH_SHORT = 4,
        ITEM_MOD_AGILITY_SHORT = 3,
        ITEM_MOD_STAMINA_SHORT = 7,
        ITEM_MOD_INTELLECT_SHORT = 5,
        ITEM_MOD_SPIRIT_SHORT = 6,
        ITEM_MOD_ATTACK_POWER_SHORT = 38,
        ITEM_MOD_RANGED_ATTACK_POWER_SHORT = 39,
        ITEM_MOD_SPELL_POWER_SHORT = 45,
        ITEM_MOD_CRIT_RATING_SHORT = 32,
        ITEM_MOD_CRIT_MELEE_RATING_SHORT = 19,
        ITEM_MOD_CRIT_RANGED_RATING_SHORT = 20,
        ITEM_MOD_CRIT_SPELL_RATING_SHORT = 21,
        ITEM_MOD_HASTE_RATING_SHORT = 36,
        ITEM_MOD_HASTE_MELEE_RATING_SHORT = 28,
        ITEM_MOD_HASTE_RANGED_RATING_SHORT = 29,
        ITEM_MOD_HASTE_SPELL_RATING_SHORT = 30,
        ITEM_MOD_HIT_RATING_SHORT = 31,
        ITEM_MOD_HIT_MELEE_RATING_SHORT = 16,
        ITEM_MOD_HIT_RANGED_RATING_SHORT = 17,
        ITEM_MOD_HIT_SPELL_RATING_SHORT = 18,
        ITEM_MOD_EXPERTISE_RATING_SHORT = 37,
        ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT = 44,
        ITEM_MOD_RESILIENCE_RATING_SHORT = 35,
        ITEM_MOD_SPELL_PENETRATION_SHORT = 47,
        ITEM_MOD_MANA_REGENERATION_SHORT = 43,
        ITEM_MOD_HEALTH_REGENERATION_SHORT = 46,
        ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 12,
        ITEM_MOD_DODGE_RATING_SHORT = 13,
        ITEM_MOD_PARRY_RATING_SHORT = 14,
        ITEM_MOD_BLOCK_RATING_SHORT = 15,
        ITEM_MOD_BLOCK_VALUE_SHORT = 48,
    }

    local EXCLUDED_INVTYPE = {
        INVTYPE_BAG = true,
        INVTYPE_QUIVER = true,
        INVTYPE_AMMO = true,
        INVTYPE_TABARD = true,
        INVTYPE_BODY = true,
    }
    local EXCLUDED_INVID = { [0] = true, [4] = true, [18] = true, [19] = true, [24] = true, [27] = true }
    local EQLOC_TO_INVID = {
        INVTYPE_HEAD = 1, INVTYPE_NECK = 2, INVTYPE_SHOULDER = 3, INVTYPE_BODY = 4, INVTYPE_CHEST = 5,
        INVTYPE_WAIST = 6, INVTYPE_LEGS = 7, INVTYPE_FEET = 8, INVTYPE_WRIST = 9, INVTYPE_HAND = 10,
        INVTYPE_FINGER = 11, INVTYPE_TRINKET = 12, INVTYPE_WEAPON = 13, INVTYPE_SHIELD = 14,
        INVTYPE_RANGED = 15, INVTYPE_CLOAK = 16, INVTYPE_2HWEAPON = 17, INVTYPE_BAG = 18,
        INVTYPE_TABARD = 19, INVTYPE_ROBE = 20, INVTYPE_WEAPONMAINHAND = 21, INVTYPE_WEAPONOFFHAND = 22,
        INVTYPE_HOLDABLE = 23, INVTYPE_AMMO = 24, INVTYPE_THROWN = 25, INVTYPE_RANGEDRIGHT = 26,
        INVTYPE_QUIVER = 27, INVTYPE_RELIC = 28,
    }

    -- Class bitmasks from WoW 3.3.5 Item.allowableClass
    local CLASS_BIT = {
        WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16,
        DEATHKNIGHT = 32, SHAMAN = 64, MAGE = 128, WARLOCK = 256, DRUID = 1024,
        DEMONHUNTER = 2048,
    }
    local CLASS_ARMOR_SUB = {
        WARRIOR = 4, PALADIN = 4, DEATHKNIGHT = 4,
        HUNTER = 3, SHAMAN = 3,
        ROGUE = 2, DRUID = 2, DEMONHUNTER = 2,
        PRIEST = 1, MAGE = 1, WARLOCK = 1,
    }
    -- Armor slots where armor subclass proficiency strictly applies (invType IDs)
    local BODY_INVID = { [1]=true, [3]=true, [5]=true, [6]=true, [7]=true, [8]=true, [9]=true, [10]=true, [20]=true }
    -- Weapon subclass IDs in Item.dbc: 0=Axe1,1=Axe2,2=Bow,3=Gun,4=Mace1,5=Mace2,6=Polearm,7=Sword1,8=Sword2,10=Staff,13=Fist,15=Dagger,16=Thrown,17=Spear,18=Crossbow,19=Wand
    local CLASS_WEP_SUB = {
        WARRIOR     = { [0]=1,[1]=1,[2]=1,[3]=1,[4]=1,[5]=1,[6]=1,[7]=1,[8]=1,[10]=1,[13]=1,[15]=1,[16]=1,[18]=1 },
        PALADIN     = { [0]=1,[1]=1,[4]=1,[5]=1,[6]=1,[7]=1,[8]=1 },
        DEATHKNIGHT = { [0]=1,[1]=1,[4]=1,[5]=1,[6]=1,[7]=1,[8]=1 },
        HUNTER      = { [0]=1,[1]=1,[2]=1,[3]=1,[6]=1,[7]=1,[8]=1,[10]=1,[13]=1,[15]=1,[16]=1,[18]=1 },
        SHAMAN      = { [0]=1,[1]=1,[4]=1,[5]=1,[10]=1,[13]=1,[15]=1 },
        ROGUE       = { [0]=1,[2]=1,[3]=1,[4]=1,[7]=1,[13]=1,[15]=1,[16]=1,[18]=1 },
        DRUID       = { [4]=1,[5]=1,[6]=1,[10]=1,[13]=1,[15]=1 },
        PRIEST      = { [4]=1,[10]=1,[15]=1,[19]=1 },
        MAGE        = { [7]=1,[10]=1,[15]=1,[19]=1 },
        WARLOCK     = { [7]=1,[10]=1,[15]=1,[19]=1 },
        DEMONHUNTER = { [0]=1,[7]=1,[13]=1,[15]=1 },
    }
    local RELIC_CLASS = { [7] = "PALADIN", [8] = "DRUID", [9] = "SHAMAN", [10] = "DEATHKNIGHT", [11] = "DEATHKNIGHT" }
    local SHIELD_CLASS = { WARRIOR = true, PALADIN = true, SHAMAN = true }
    local LIVE_RELIC_SUB = {
        ["Манускрипты"] = "PALADIN", ["Манускрипт"] = "PALADIN", ["Librams"] = "PALADIN", ["Libram"] = "PALADIN",
        ["Идолы"] = "DRUID", ["Идол"] = "DRUID", ["Idols"] = "DRUID", ["Idol"] = "DRUID",
        ["Тотемы"] = "SHAMAN", ["Тотем"] = "SHAMAN", ["Totems"] = "SHAMAN", ["Totem"] = "SHAMAN",
        ["Печати"] = "DEATHKNIGHT", ["Печать"] = "DEATHKNIGHT", ["Sigils"] = "DEATHKNIGHT", ["Sigil"] = "DEATHKNIGHT",
    }
    local LIVE_ARMOR_SUB = {
        ["Ткань"] = 1, ["Тканевые"] = 1, ["Cloth"] = 1,
        ["Кожа"] = 2, ["Кожаные"] = 2, ["Leather"] = 2,
        ["Кольчуга"] = 3, ["Кольчужные"] = 3, ["Mail"] = 3,
        ["Латы"] = 4, ["Латные"] = 4, ["Plate"] = 4,
    }
    local CLASS_NAME_FALLBACK = {
        ["Воин"] = "WARRIOR", ["Warrior"] = "WARRIOR",
        ["Паладин"] = "PALADIN", ["Paladin"] = "PALADIN",
        ["Охотник"] = "HUNTER", ["Охотница"] = "HUNTER", ["Hunter"] = "HUNTER",
        ["Разбойник"] = "ROGUE", ["Разбойница"] = "ROGUE", ["Rogue"] = "ROGUE",
        ["Жрец"] = "PRIEST", ["Жрица"] = "PRIEST", ["Priest"] = "PRIEST",
        ["Рыцарь смерти"] = "DEATHKNIGHT", ["Death Knight"] = "DEATHKNIGHT",
        ["Шаман"] = "SHAMAN", ["Шаманка"] = "SHAMAN", ["Shaman"] = "SHAMAN",
        ["Маг"] = "MAGE", ["Mage"] = "MAGE",
        ["Чернокнижник"] = "WARLOCK", ["Чернокнижница"] = "WARLOCK", ["Warlock"] = "WARLOCK",
        ["Друид"] = "DRUID", ["Druid"] = "DRUID",
        ["Охотник на демонов"] = "DEMONHUNTER", ["Demon Hunter"] = "DEMONHUNTER",
    }

    local scanTip = CreateFrame("GameTooltip", "AttuneParserScanTip", UIParent, "GameTooltipTemplate")
    local classNameMap = nil

    local function GetClassNameMap()
        if classNameMap then return classNameMap end
        classNameMap = {}
        for nm, tok in pairs(CLASS_NAME_FALLBACK) do classNameMap[nm] = tok end
        for tok, nm in pairs(LOCALIZED_CLASS_NAMES_MALE or {}) do classNameMap[nm] = tok end
        for tok, nm in pairs(LOCALIZED_CLASS_NAMES_FEMALE or {}) do classNameMap[nm] = tok end
        return classNameMap
    end

    local function StripColorsTrim(txt)
        if type(txt) ~= "string" then return "" end
        return txt:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s+", ""):gsub("%s+$", "")
    end

    local function ParseClassRestrictionLine(cleanTxt, clsPrefix, cmap)
        if not cleanTxt or cleanTxt == "" then return nil, false end
        local list = nil
        if clsPrefix and clsPrefix ~= "" and cleanTxt:sub(1, #clsPrefix) == clsPrefix then
            list = cleanTxt:sub(#clsPrefix + 1)
        elseif cleanTxt:sub(1, 14) == "Классы: " then
            list = cleanTxt:sub(15)
        elseif cleanTxt:sub(1, 9) == "Classes: " then
            list = cleanTxt:sub(10)
        end
        if list then
            local mask = 0
            local allKnown = true
            local bits = CLASS_BIT
            for cnm in list:gmatch("[^,]+") do
                local cnmTrim = cnm:gsub("^%s+", ""):gsub("%s+$", "")
                local tok = cmap[cnmTrim]
                if tok and bits[tok] then
                    mask = mask + bits[tok]
                else
                    allKnown = false
                end
            end
            if allKnown and mask > 0 then
                return mask, false
            end
        end
        local wrongClsStr = rawget(_G, "ITEM_WRONG_CLASS")
        if (type(wrongClsStr) == "string" and wrongClsStr ~= "" and cleanTxt == wrongClsStr)
            or cleanTxt == "Предмет предназначен для другого класса"
            or cleanTxt == "You are not the right class"
        then
            return nil, true
        end
        return nil, false
    end

    -- Delegate to shared AP.HasBitMask (safe against flag == 0 and missing bit lib)
    local hasFlag = AP.HasBitMask

    local function DataHasStatsAndName(eid)
        local raw = AP.Data and AP.Data.Items and AP.Data.Items[eid]
        if type(raw) ~= "string" then return false, false, false end
        local _, _, _, _, _, _, _, flags, _, _, _, _, _, nm = strsplit("|", raw)
        local fl = tonumber(flags) or 0
        return true, hasFlag(fl, 1), (nm ~= nil and nm ~= "")
    end

    function AP.UnpackSavedItemStat(sv)
        if type(sv) == "table" then return sv end
        if type(sv) ~= "string" or sv == "" then return nil end
        local q, ilvl, req, inv, armor, hp, fl, allowCls, statStr, nm = strsplit("|", sv)
        local flags = tonumber(fl) or 0
        local stTbl, cSum = {}, 0
        if statStr and statStr ~= "" then
            for pair in statStr:gmatch("[^,]+") do
                local sk, svv = pair:match("^(%d+):(%-?%d+)$")
                local sid, val = tonumber(sk), tonumber(svv)
                if sid and val and val ~= 0 then
                    stTbl[sid] = val
                    if val > 0 and sid ~= 1 and sid ~= 1000 then
                        cSum = cSum + val
                    end
                end
            end
        end
        local invN = tonumber(inv) or 0
        return {
            q = tonumber(q) or 0,
            ilvl = tonumber(ilvl) or 0,
            req = tonumber(req) or 0,
            inv = invN,
            eqLoc = (hasFlag(flags, 32) or invN > 0) and "" or nil,
            armor = tonumber(armor) or 0,
            hp = tonumber(hp) or 0,
            allowCls = tonumber(allowCls) or -1,
            stats = stTbl,
            coreSum = cSum,
            noAtt = hasFlag(flags, 1),
            resOnly = hasFlag(flags, 2),
            rand = hasFlag(flags, 4),
            clsScanned = hasFlag(flags, 8),
            statsScanned = hasFlag(flags, 16),
            name = (nm and nm ~= "") and nm or nil,
        }
    end

    function AP.PackSavedItemStat(eid, ext)
        if type(ext) == "string" then return ext end
        if type(ext) ~= "table" then return nil end
        local _, _, hasDataName = DataHasStatsAndName(eid)
        local invN = tonumber(ext.inv) or 0
        if invN == 0 and ext.eqLoc and EQLOC_TO_INVID[ext.eqLoc] then
            invN = EQLOC_TO_INVID[ext.eqLoc]
        end
        local fl = 0
        if ext.noAtt then fl = fl + 1 end
        if ext.resOnly then fl = fl + 2 end
        if ext.rand then fl = fl + 4 end
        if ext.clsScanned then fl = fl + 8 end
        if ext.statsScanned then fl = fl + 16 end
        if ext.eqLoc ~= nil or invN > 0 then fl = fl + 32 end
        local parts = {}
        if type(ext.stats) == "table" then
            for sid, val in pairs(ext.stats) do
                local nsid, nval = tonumber(sid), tonumber(val)
                if nsid and nval and nval ~= 0 then
                    parts[#parts + 1] = nsid .. ":" .. nval
                end
            end
        end
        local nm = ""
        if (not hasDataName) and type(ext.name) == "string" and ext.name ~= "" then
            nm = ext.name:gsub("[|\r\n]", " ")
        end
        return string.format("%d|%d|%d|%d|%d|%d|%d|%d|%s|%s",
            tonumber(ext.q) or 0,
            tonumber(ext.ilvl) or 0,
            tonumber(ext.req) or 0,
            invN,
            tonumber(ext.armor) or 0,
            tonumber(ext.hp) or 0,
            fl,
            tonumber(ext.allowCls) or -1,
            table.concat(parts, ","),
            nm)
    end

    function AP.SaveItemStatCompact(eid, ext)
        if not eid or type(ext) ~= "table" then return false end
        AttuneParserDB = AttuneParserDB or {}
        if ext.allowCls and ext.allowCls > 0 then
            AttuneParserDB.itemClassMask = AttuneParserDB.itemClassMask or {}
            AttuneParserDB.itemClassMask[eid] = ext.allowCls
        end
        local _, dataStatsKnown = DataHasStatsAndName(eid)
        AttuneParserDB.itemStats = AttuneParserDB.itemStats or {}
        if dataStatsKnown then
            AttuneParserDB.itemStats[eid] = nil
            return false
        end
        local packed = AP.PackSavedItemStat(eid, ext)
        if packed then
            AttuneParserDB.itemStats[eid] = packed
            return true
        end
        return false
    end

    function AP.CompactItemStatsDB(force)
        if type(AttuneParserDB) ~= "table" then return 0, 0 end
        if not force and AttuneParserDB.itemStatsFmt == 2 then return 0, 0 end
        local svTbl = AttuneParserDB.itemStats
        if type(svTbl) ~= "table" then
            AttuneParserDB.itemStatsFmt = 2
            return 0, 0
        end
        AttuneParserDB.itemClassMask = AttuneParserDB.itemClassMask or {}
        local kept, pruned = 0, 0
        for eid, v in pairs(svTbl) do
            local inData, dataStatsKnown = DataHasStatsAndName(eid)
            if type(v) == "table" then
                local clsM = (v.allowCls and v.allowCls > 0 and v.allowCls) or (v.clsMask and v.clsMask > 0 and v.clsMask) or nil
                if clsM then AttuneParserDB.itemClassMask[eid] = clsM end
                local hasSt = (type(v.stats) == "table" and next(v.stats) ~= nil)
                local hasMeta = (v.noAtt == true) or (v.resOnly == true) or (v.rand == true)
                    or (type(v.eqLoc) == "string" and v.eqLoc ~= "")
                    or (tonumber(v.inv) or 0) > 0
                if dataStatsKnown or (not inData and not hasSt) or (not hasSt and not hasMeta) then
                    svTbl[eid] = nil
                    pruned = pruned + 1
                else
                    svTbl[eid] = AP.PackSavedItemStat(eid, v)
                    kept = kept + 1
                end
            elseif type(v) == "string" then
                if dataStatsKnown then
                    svTbl[eid] = nil
                    pruned = pruned + 1
                else
                    kept = kept + 1
                end
            else
                svTbl[eid] = nil
                pruned = pruned + 1
            end
        end
        AttuneParserDB.itemStatsFmt = 2
        return kept, pruned
    end

    local function ApplySavedItemStatOverlay(rec, eid)
        local rawSv = AttuneParserDB and AttuneParserDB.itemStats and AttuneParserDB.itemStats[eid]
        if not rawSv then return end
        local sv = AP.UnpackSavedItemStat(rawSv)
        if not sv then return end
        if (not rec.allowCls or rec.allowCls <= 0) then
            if sv.allowCls and sv.allowCls > 0 then rec.allowCls = sv.allowCls end
            if sv.clsMask and sv.clsMask > 0 then rec.allowCls = sv.clsMask end
        end
        if not rec.statsKnown then
            rec.statsKnown = true
            if sv.name and sv.name ~= "" then rec.name = sv.name end
            if sv.q and sv.q > 0 then rec.quality = sv.q end
            if sv.ilvl and sv.ilvl > 0 then rec.ilvl = sv.ilvl end
            if sv.inv ~= nil or sv.eqLoc ~= nil then rec.invKnown = true end
            if sv.inv and sv.inv > 0 and rec.inv == 0 then rec.inv = sv.inv end
            if sv.eqLoc and sv.eqLoc ~= "" and rec.inv == 0 and EQLOC_TO_INVID[sv.eqLoc] then
                rec.inv = EQLOC_TO_INVID[sv.eqLoc]
            end
            if sv.req ~= nil then rec.req = sv.req end
            if sv.armor then rec.armor = sv.armor end
            if sv.hp then rec.hp = sv.hp end
            if sv.rand then rec.hasRandomSuffix = true end
            if sv.noAtt then rec.noAttune = true end
            if sv.resOnly then rec.resOnly = true end
            if sv.stats then
                local stTbl, cSum = {}, 0
                for sid, val in pairs(sv.stats) do
                    local nsid, nval = tonumber(sid), tonumber(val)
                    if nsid and nval and nval ~= 0 then
                        stTbl[nsid] = nval
                        if nval > 0 and nsid ~= 1 and nsid ~= 1000 then
                            cSum = cSum + nval
                        end
                    end
                end
                rec.stats = stTbl
                rec.coreSum = cSum
            end
        end
    end

    function AP.ParseItemRecord(eid)
        eid = tonumber(eid)
        if not eid then return nil end
        local cache = AP._mem.itemMetaCache
        if cache[eid] then return cache[eid] end

        local raw = AP.Data and AP.Data.Items and AP.Data.Items[eid]
        local rec
        if type(raw) == "string" then
            local cls, sub, inv, q, ilvl, req, armor, flags, dmask, pz, allowCls, hp, statStr, name =
                raw:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|(.*)$")
            local stats = {}
            local coreSum = 0
            if statStr and statStr ~= "" then
                for pair in statStr:gmatch("[^,]+") do
                    local sk, sv = pair:match("^(%d+):(%-?%d+)$")
                    local sid, val = tonumber(sk), tonumber(sv)
                    if sid and val and val ~= 0 then
                        stats[sid] = (stats[sid] or 0) + val
                        if val > 0 and sid ~= 1 and sid ~= 1000 then
                            coreSum = coreSum + val
                        end
                    end
                end
            end
            local fl = tonumber(flags) or 0
            rec = {
                id = eid,
                cls = tonumber(cls) or 0,
                sub = tonumber(sub) or 0,
                inv = tonumber(inv) or 0,
                quality = tonumber(q) or 0,
                ilvl = tonumber(ilvl) or 0,
                req = tonumber(req) or -1,
                armor = tonumber(armor) or 0,
                flags = fl,
                diffMask = tonumber(dmask) or 0,
                primaryZone = tonumber(pz) or 0,
                allowCls = tonumber(allowCls) or -1,
                hp = tonumber(hp) or 0,
                stats = stats,
                coreSum = coreSum,
                name = (name and name ~= "") and name or nil,
                statsKnown = hasFlag(fl, 1),
                invKnown = hasFlag(fl, 1),
                hasRandomSuffix = hasFlag(fl, 2),
                isBoE = hasFlag(fl, 4),
                fac = hasFlag(fl, 8) and "A" or (hasFlag(fl, 16) and "H" or nil),
                noAttune = hasFlag(fl, 32),
                resOnly = hasFlag(fl, 64),
            }
        else
            rec = {
                id = eid, cls = 0, sub = 0, inv = 0, quality = 0, ilvl = 0,
                req = -1, armor = 0, flags = 0, diffMask = 0, primaryZone = 0,
                allowCls = -1, hp = 0, stats = {}, coreSum = 0,
                statsKnown = false, invKnown = false, hasRandomSuffix = false, isBoE = false,
                noAttune = (eid >= 810000 and eid <= 810999),
            }
        end

        -- Overlay live AttuneAtlas faction if global loaded
        local ifac = rawget(_G, "AttuneAtlasItemFaction")
        if ifac and ifac[eid] and not rec.fac then
            rec.fac = ifac[eid]
        end

        -- Overlay persisted class bitmask if offline record lacked allowCls
        local savedMask = AttuneParserDB and AttuneParserDB.itemClassMask and AttuneParserDB.itemClassMask[eid]
        if savedMask and savedMask > 0 and (not rec.allowCls or rec.allowCls <= 0) then
            rec.allowCls = savedMask
        end

        -- Overlay SavedVariables runtime-learned data if offline record lacked WDB stats
        ApplySavedItemStatOverlay(rec, eid)

        -- Do not retain empty records for uncached, unknown tooltips.
        if raw or rec.statsKnown then cache[eid] = rec end
        return rec
    end

    local RPP_ANCHORS = {
        { 1, 4 }, { 10, 8 }, { 20, 14 }, { 30, 21 }, { 40, 28 }, { 50, 35 }, { 60, 42 },
        { 65, 45 }, { 70, 48 }, { 80, 54 }, { 90, 60 }, { 100, 67 }, { 115, 77 },
        { 130, 88 }, { 150, 102 }, { 175, 120 }, { 187, 130 }, { 200, 142 },
        { 219, 160 }, { 232, 174 }, { 251, 195 }, { 264, 212 }, { 277, 230 }, { 300, 260 },
    }
    local SUFFIX_SLOT_MUL = {
        INVTYPE_HEAD = 1.0, INVTYPE_CHEST = 1.0, INVTYPE_ROBE = 1.0, INVTYPE_LEGS = 1.0, INVTYPE_2HWEAPON = 1.0,
        INVTYPE_SHOULDER = 0.75, INVTYPE_WAIST = 0.75, INVTYPE_FEET = 0.75, INVTYPE_HAND = 0.75, INVTYPE_TRINKET = 0.75,
        INVTYPE_NECK = 0.5625, INVTYPE_WRIST = 0.5625, INVTYPE_FINGER = 0.5625, INVTYPE_CLOAK = 0.5625,
        INVTYPE_SHIELD = 0.5625, INVTYPE_HOLDABLE = 0.5625, INVTYPE_WEAPON = 0.5625,
        INVTYPE_WEAPONMAINHAND = 0.5625, INVTYPE_WEAPONOFFHAND = 0.5625,
        INVTYPE_RANGED = 0.42, INVTYPE_RANGEDRIGHT = 0.42, INVTYPE_THROWN = 0.42,
        INVTYPE_RELIC = 0.31,
    }
    local SUFFIX_INVID_MUL = {
        [1] = 1.0, [5] = 1.0, [7] = 1.0, [17] = 1.0, [20] = 1.0,
        [3] = 0.75, [6] = 0.75, [8] = 0.75, [10] = 0.75, [12] = 0.75,
        [2] = 0.5625, [9] = 0.5625, [11] = 0.5625, [13] = 0.5625, [14] = 0.5625,
        [16] = 0.5625, [21] = 0.5625, [22] = 0.5625, [23] = 0.5625,
        [15] = 0.42, [25] = 0.42, [26] = 0.42, [28] = 0.31,
    }

    function AP.EstimateRandomSuffixFactor(ilvl, quality, eqLocOrInv)
        ilvl = tonumber(ilvl) or 0
        if ilvl <= 0 then ilvl = 60 end
        local pts = RPP_ANCHORS[#RPP_ANCHORS][2]
        if ilvl <= RPP_ANCHORS[1][1] then
            pts = RPP_ANCHORS[1][2]
        else
            for i = 2, #RPP_ANCHORS do
                local a, b = RPP_ANCHORS[i - 1], RPP_ANCHORS[i]
                if ilvl <= b[1] then
                    local t = (ilvl - a[1]) / math.max(1, b[1] - a[1])
                    pts = a[2] + (b[2] - a[2]) * t
                    break
                end
            end
        end
        local q = tonumber(quality) or 2
        local qMul = (q >= 4 and 1.56) or (q == 3 and 1.25) or 1.0
        local sMul = 0.75
        if type(eqLocOrInv) == "string" and SUFFIX_SLOT_MUL[eqLocOrInv] then
            sMul = SUFFIX_SLOT_MUL[eqLocOrInv]
        elseif type(eqLocOrInv) == "number" and SUFFIX_INVID_MUL[eqLocOrInv] then
            sMul = SUFFIX_INVID_MUL[eqLocOrInv]
        end
        return math.max(1, math.floor(pts * qMul * sMul + 0.5))
    end

    local TIP_STAT_PATTERNS = {
        { pat = "к силе атаки", sid = 38 },
        { pat = "силы атаки", sid = 38 },
        { pat = "силу атаки", sid = 38 },
        { pat = "к силе заклинаний", sid = 45 },
        { pat = "силы заклинаний", sid = 45 },
        { pat = "силу заклинаний", sid = 45 },
        { pat = "проникающ", sid = 47 },
        { pat = "пробивания брони", sid = 44 },
        { pat = "пробиванию брони", sid = 44 },
        { pat = "показатель блокирования", sid = 48 },
        { pat = "показателю блокирования", sid = 48 },
        { pat = "восстановление маны", sid = 43 },
        { pat = "восстановлению маны", sid = 43 },
        { pat = "ед маны раз в 5", sid = 43 },
        { pat = "маны раз в 5", sid = 43 },
        { pat = "к силе", sid = 4 },
        { pat = "к ловкости", sid = 3 },
        { pat = "к выносливости", sid = 7 },
        { pat = "к интеллекту", sid = 5 },
        { pat = "к духу", sid = 6 },
        { pat = "рейтинг защиты", sid = 12 },
        { pat = "рейтингу защиты", sid = 12 },
        { pat = "рейтинг уклонения", sid = 13 },
        { pat = "рейтингу уклонения", sid = 13 },
        { pat = "рейтинг парирования", sid = 14 },
        { pat = "рейтингу парирования", sid = 14 },
        { pat = "рейтинг блокирования", sid = 15 },
        { pat = "рейтингу блокирования", sid = 15 },
        { pat = "рейтинг меткости", sid = 31 },
        { pat = "рейтингу меткости", sid = 31 },
        { pat = "рейтинг критического", sid = 32 },
        { pat = "рейтингу критического", sid = 32 },
        { pat = "рейтинг устойчивости", sid = 35 },
        { pat = "рейтингу устойчивости", sid = 35 },
        { pat = "рейтинг скорости", sid = 36 },
        { pat = "рейтингу скорости", sid = 36 },
        { pat = "рейтинг мастерства", sid = 37 },
        { pat = "рейтингу мастерства", sid = 37 },
        { pat = "armor penetration", sid = 44 },
        { pat = "spell penetration", sid = 47 },
        { pat = "block value", sid = 48 },
        { pat = "mana per 5", sid = 43 },
        { pat = "strength", sid = 4 },
        { pat = "agility", sid = 3 },
        { pat = "stamina", sid = 7 },
        { pat = "intellect", sid = 5 },
        { pat = "spirit", sid = 6 },
        { pat = "attack power", sid = 38 },
        { pat = "spell power", sid = 45 },
        { pat = "critical strike rating", sid = 32 },
        { pat = "hit rating", sid = 31 },
        { pat = "haste rating", sid = 36 },
        { pat = "defense rating", sid = 12 },
        { pat = "dodge rating", sid = 13 },
        { pat = "parry rating", sid = 14 },
    }

    function AP.ExtractLiveStatsAndMeta(eid, link)
        local targetLink = link or ("item:" .. eid)
        local nm, giLink, q, ilvl, reqLvl, _, _, _, eqLoc = GetItemInfo(targetLink)
        if not nm then return nil end
        local statLink = giLink or targetLink

        local stTbl = {}
        local coreSum = 0
        local armor = 0
        local hpVal = 0
        local hasAnyMod = false
        local hasRes = false

        if type(GetItemStats) == "function" then
            local ok, rawStats = pcall(GetItemStats, statLink)
            if ok and type(rawStats) == "table" then
                for k, v in pairs(rawStats) do
                    if type(v) == "number" and v ~= 0 then
                        if k == "RESISTANCE0_NAME" then
                            armor = v
                        elseif k:find("RESISTANCE", 1, true) then
                            hasRes = true
                        elseif k == "ITEM_MOD_HEALTH_SHORT" then
                            hpVal = hpVal + v
                            hasAnyMod = true
                        elseif ITEM_MOD_WHITELIST[k] then
                            local sid = ITEM_MOD_WHITELIST[k]
                            stTbl[sid] = (stTbl[sid] or 0) + v
                            if v > 0 then coreSum = coreSum + v end
                            hasAnyMod = true
                        elseif k:find("ITEM_MOD_", 1, true) then
                            hasAnyMod = true
                        end
                    end
                end
            end
        end

        local excluded = EXCLUDED_INVTYPE[eqLoc or ""] or false
        if eqLoc == "" or (eid >= 810000 and eid <= 810999) or (q and q < 2) then
            excluded = true
        end
        if (ilvl or 0) <= 1 and not hasAnyMod and q ~= 7 then
            excluded = true
        end
        if type(_G.ATC_NoAttune) == "function" then
            local okn, na = pcall(_G.ATC_NoAttune, statLink, eid)
            if okn and na then excluded = true end
        end

        -- Scan tooltip for class restriction, random-enchant flag, and fallback stat lines (e.g. negative random suffixes)
        local allowCls = -1
        local clsScanned = false
        local isRand = false
        local needTipStats = (coreSum <= 0)
        if not AP.IsInCombat() then
            scanTip:SetOwner(UIParent, "ANCHOR_NONE")
            scanTip:ClearLines()
            local okt = pcall(function() scanTip:SetHyperlink(statLink) end)
            if okt then
                local nLines = scanTip:NumLines() or 0
                if nLines >= 2 then clsScanned = true end
                local fmt = ITEM_CLASSES_ALLOWED or "Классы: %s"
                local clsPrefix = fmt:match("^(.-)%%s") or "Классы: "
                local cmap = GetClassNameMap()
                local rndTxt = ITEM_RANDOM_ENCHANT or "Случайное усиление"
                for i = 2, nLines do
                    local fs = _G["AttuneParserScanTipTextLeft" .. i]
                    local txt = fs and fs:GetText()
                    if txt then
                        local clean = StripColorsTrim(txt)
                        local parsedMask = ParseClassRestrictionLine(clean, clsPrefix, cmap)
                        if parsedMask and parsedMask > 0 then
                            allowCls = parsedMask
                        elseif (clean:find(rndTxt, 1, true) or clean:find("<Случайные", 1, true) or clean:find("Random enchantment", 1, true)) and not link then
                            isRand = true
                        elseif needTipStats then
                            local low = AP.Norm and AP.Norm(clean) or clean:lower()
                            -- Skip temporary Use/Proc effects so proc trinkets are never saved as permanent base stats
                            local isTempEffect = low:find("^использование ") or low:find("^use ")
                                or low == "использование" or low == "use"
                                or low:find("вероятност", 1, true) or low:find("шанс", 1, true)
                                or low:find("при попадан", 1, true) or low:find("chance on", 1, true)
                                or low:find("на %d+ сек") or low:find("for %d+ sec")
                                or low:find("в течение %d+") or low:find("на %d+ мин") or low:find("for %d+ min")
                            local isArmorLine = (low:find("брон", 1, true) or low:find("armor", 1, true))
                                and not low:find("пробивания брони", 1, true) and not low:find("пробиванию брони", 1, true)
                                and not low:find("armor penetration", 1, true)
                            local val = (not isTempEffect and not isArmorLine and not low:find("сопротивл", 1, true))
                                and (tonumber(clean:match("^%+(%d+)"))
                                    or tonumber(low:match("на (%d+)"))
                                    or tonumber(low:match("восстанавливает (%d+)"))
                                    or tonumber(low:match("restores (%d+)"))
                                    or tonumber(low:match("by (%d+)")))
                                or nil
                            if val and val > 0 then
                                for _, sp in ipairs(TIP_STAT_PATTERNS) do
                                    if low:find(sp.pat, 1, true) then
                                        stTbl[sp.sid] = (stTbl[sp.sid] or 0) + val
                                        coreSum = coreSum + val
                                        hasAnyMod = true
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
            end
            scanTip:Hide()
        end

        if allowCls > 0 and AttuneParserDB then
            AttuneParserDB.itemClassMask = AttuneParserDB.itemClassMask or {}
            AttuneParserDB.itemClassMask[eid] = allowCls
        end

        local resOnly = (not hasAnyMod) and hasRes
        return {
            name = nm,
            q = q or 0,
            ilvl = ilvl or 0,
            req = reqLvl or 0,
            inv = (eqLoc and EQLOC_TO_INVID[eqLoc]) or 0,
            eqLoc = eqLoc or "",
            armor = armor,
            hp = hpVal,
            stats = stTbl,
            coreSum = coreSum,
            noAtt = excluded,
            resOnly = resOnly,
            rand = isRand,
            allowCls = allowCls,
            clsScanned = clsScanned or nil,
        }
    end

    function AP.GetSeenSuffix(eid, sfx, factor)
        local seen = AttuneParserDB and AttuneParserDB.seenSuffixes
        local variants = seen and seen[eid]
        local row = variants and variants[sfx]
        local revision = AP.Data.suffixRevision and AP.Data.suffixRevision[eid]
        if row and row.revision == revision and (row.coreSum or 0) > 0
            and (not factor or (not row.est and row.uid == factor)) then
            return row
        end
    end
    function AP:GetItemStats(itemId, sfxOrLink, metaHint)
        local eid = AP.ExtractItemId(itemId)
        if not eid then return nil, 0, 0, 0 end

        local sfx = 0
        local fullLink = nil
        local uid = 0
        if type(sfxOrLink) == "string" and sfxOrLink:find("item:", 1, true) then
            fullLink = sfxOrLink
            sfx = AP.ExtractSuffix(sfxOrLink)
            uid = AP.ExtractSuffixFactor(sfxOrLink)
        elseif type(sfxOrLink) == "number" then
            sfx = sfxOrLink
        end

        if sfx ~= 0 then
            local isEstimatedUid = (metaHint and metaHint.uidEstimated == true) or (sfx < 0 and uid == 0)
            local exactFactor = sfx < 0 and uid ~= 0 and not isEstimatedUid
            -- A negative suffix scales with the link factor. Never reuse another
            -- factor when the exact link has not loaded yet.
            local cachedSuf = AP.GetSeenSuffix(eid, sfx, exactFactor and uid)
            if not cachedSuf then
                local usedEst = isEstimatedUid
                local sLink = fullLink
                if sfx < 0 and uid == 0 then
                    local rec0 = AP.ParseItemRecord(eid)
                    local giQ, giIlvl, giEq
                    if type(GetItemInfo) == "function" then
                        local _, _, q, il, _, _, _, _, eq = GetItemInfo(eid)
                        giQ, giIlvl, giEq = q, il, eq
                    end
                    local il = tonumber((giIlvl and giIlvl > 0 and giIlvl) or (metaHint and metaHint.ilvl) or (rec0 and rec0.ilvl)) or 0
                    local ql = tonumber((giQ and giQ > 0 and giQ) or (metaHint and metaHint.quality) or (rec0 and rec0.quality)) or 2
                    local eq = (giEq and giEq ~= "" and giEq) or (metaHint and metaHint.eqLoc) or (rec0 and rec0.inv)
                    local estFactor = AP.EstimateRandomSuffixFactor(il, ql, eq)
                    sLink = "item:" .. eid .. ":0:0:0:0:0:" .. sfx .. ":" .. estFactor
                    usedEst = true
                elseif not sLink then
                    sLink = "item:" .. eid .. ":0:0:0:0:0:" .. sfx .. ":0"
                end
                local ext = AP.ExtractLiveStatsAndMeta(eid, sLink)
                if ext and (ext.coreSum or 0) > 0 then
                    cachedSuf = {
                        name = ext.name,
                        stats = ext.stats,
                        coreSum = ext.coreSum,
                        armor = ext.armor,
                        hp = ext.hp,
                        est = usedEst or nil,
                        uid = exactFactor and uid or nil,
                        revision = AP.Data.suffixRevision and AP.Data.suffixRevision[eid],
                    }
                    local seen = AttuneParserDB and AttuneParserDB.seenSuffixes
                    if not seen then
                        AttuneParserDB = AttuneParserDB or {}
                        seen = {}
                        AttuneParserDB.seenSuffixes = seen
                    end
                    local variants = seen[eid]
                    if not variants then variants = {}; seen[eid] = variants end
                    variants[sfx] = cachedSuf
                elseif ext and not cachedSuf then
                    -- Return live metadata without poisoning persistent cache with 0 stats
                    return ext.stats or {}, ext.coreSum or 0, ext.armor or 0, ext.hp or 0
                end
            end
            if cachedSuf and (cachedSuf.coreSum or 0) > 0 then
                return cachedSuf.stats or {}, cachedSuf.coreSum or 0, cachedSuf.armor or 0, cachedSuf.hp or 0
            end
        end

        local rec = AP.ParseItemRecord(eid)
        return rec.stats, rec.coreSum, rec.armor, rec.hp
    end

    local function ScanCachedItemClassMask(eid, tipLink)
        local cCache = AP._mem and AP._mem.clsScanCache and AP._mem.clsScanCache() or nil
        if cCache and cCache[eid] ~= nil then
            return cCache[eid]
        end
        if AP.IsInCombat() or not scanTip or type(scanTip.SetHyperlink) ~= "function" then
            return nil
        end
        scanTip:SetOwner(UIParent, "ANCHOR_NONE")
        scanTip:ClearLines()
        local okt = pcall(function() scanTip:SetHyperlink(tipLink or ("item:" .. eid)) end)
        local res = 0
        if okt then
            local nLines = scanTip:NumLines() or 0
            local fmt = ITEM_CLASSES_ALLOWED or "Классы: %s"
            local clsPrefix = fmt:match("^(.-)%%s") or "Классы: "
            local cmap = GetClassNameMap()
            for i = 2, nLines do
                local fs = _G["AttuneParserScanTipTextLeft" .. i]
                local txt = fs and fs:GetText()
                if txt then
                    local clean = StripColorsTrim(txt)
                    local mask, wrongCls = ParseClassRestrictionLine(clean, clsPrefix, cmap)
                    if mask and mask > 0 then
                        res = mask
                        break
                    elseif wrongCls then
                        res = -2
                    end
                end
            end
            if nLines < 2 then res = nil end
        else
            res = nil
        end
        scanTip:Hide()
        if res ~= nil then
            if cCache then cCache[eid] = res end
            if res > 0 and AttuneParserDB then
                AttuneParserDB.itemClassMask = AttuneParserDB.itemClassMask or {}
                AttuneParserDB.itemClassMask[eid] = res
            end
        end
        return res
    end

    function AP:CanHeroAbsorb(itemId, link, metaHint, bulkFast)
        local eid = AP.ExtractItemId(itemId)
        if not eid then return false, false, "invalid" end

        local useCache = (not link) and (not metaHint)
        local aCache = useCache and AP._mem.absorbCache() or nil
        if aCache and aCache[eid] then
            local c = aCache[eid]
            if bulkFast or not c[4] then
                return c[1], c[2], c[3]
            end
        end

        local rec = AP.ParseItemRecord(eid)
        local hasDbMeta = (AP.Data and AP.Data.Items and AP.Data.Items[eid] ~= nil) and (rec.quality > 0 or rec.invKnown)
        local usable, accOk, reason = true, true, nil
        local giNm, giLink, giQ, giIlvl, _, giType, giSubType, _, giEq
        -- Bulk zone scans (GetZoneAnalysis across 80+ zones / 10k+ items) must NEVER hammer
        -- GetItemInfo / CustomAttuneItemStatus / scanTip:SetHyperlink on known catalog items:
        -- doing so caused 9,500+ GetItemInfo + 5,000+ SetHyperlink calls in 1 frame (2-3s freeze!).
        if (not bulkFast or not hasDbMeta) and type(GetItemInfo) == "function" then
            if link then giNm, giLink, giQ, giIlvl, _, giType, giSubType, _, giEq = GetItemInfo(link) end
            if not giNm then giNm, giLink, giQ, giIlvl, _, giType, giSubType, _, giEq = GetItemInfo(eid) end
        end
        local isCached = (giNm ~= nil)

        local effQ = nil
        if giQ ~= nil then
            effQ = tonumber(giQ)
        elseif rec.quality and rec.quality > 0 then
            effQ = rec.quality
        elseif metaHint and metaHint.quality ~= nil then
            effQ = tonumber(metaHint.quality)
        end
        local invExcluded = (rec.inv > 0 and EXCLUDED_INVID[rec.inv])
            or (rec.inv == 0 and rec.invKnown and (not giEq or giEq == ""))
        if rec.noAttune or invExcluded or (giEq and EXCLUDED_INVTYPE[giEq]) or (effQ ~= nil and effQ < 2) then
            usable, accOk, reason = false, false, "no_attune"
        elseif isCached and (not giEq or giEq == "") and rec.inv == 0 then
            usable, accOk, reason = false, false, "no_attune"
        else
            local blankTbl = rawget(_G, "STORE_DATA_BLANK")
            local cat3Tbl = rawget(_G, "ATC_CAT3")
            local bl1209Tbl = rawget(_G, "ATC_BL1209")
            if (eid >= 810000 and eid <= 810999) or eid == 44731
                or (cat3Tbl and cat3Tbl[eid] == true)
                or (blankTbl and blankTbl[eid] == true)
                or (bl1209Tbl and bl1209Tbl[eid] == true) then
                usable, accOk, reason = false, false, "no_attune"
            elseif (not bulkFast or not hasDbMeta) and type(_G.ATC_NoAttune) == "function" then
                -- Custom_Attune ATC_NoAttune checks 810000..810999, 44731, ATTBL_1209 (293 items),
                -- ATC_CAT3 and STORE_DATA_BLANK safely even when GetItemInfo is uncached.
                local okn, na = pcall(_G.ATC_NoAttune, link or ("item:" .. eid), eid)
                if okn and na then usable, accOk, reason = false, false, "no_attune" end
            end
        end

        if usable then
            local pf = UnitFactionGroup and UnitFactionGroup("player")
            local pChar = (pf == "Alliance" and "A") or (pf == "Horde" and "H") or nil
            if rec.fac and pChar and rec.fac ~= pChar then
                usable, accOk, reason = false, false, "faction"
            end
        end

        if usable then
            local _, playerClass = UnitClass("player")
            local hasSrvStatus = (type(_G.CustomAttuneItemStatus) == "function")
            -- Call server CustomAttuneItemStatus ONLY on single-item / unknown-meta checks (never 8,000x in bulk zone scan!)
            if (not bulkFast or not hasDbMeta) and isCached and (link or rec.allowCls == -1) and hasSrvStatus then
                local sfx = link and AP.ExtractSuffix(link) or 0
                local oks, _, cant, _, attun = pcall(_G.CustomAttuneItemStatus, eid, 0, sfx)
                if oks and attun == false then
                    usable, accOk, reason = false, false, "no_attune"
                elseif oks and cant == true then
                    usable, accOk, reason = false, true, "class"
                end
            end

            -- Fallback tooltip class scan ONLY on direct/single-item checks (NEVER in bulk zone scans:
            -- scanning 5,000+ tooltips via SetHyperlink in 1 frame freezes the client for 2-3s!)
            if (not bulkFast) and usable and isCached and (not rec.allowCls or rec.allowCls <= 0)
                and (not hasSrvStatus or not rec.statsKnown or (rec.cls == 4 and BODY_INVID[rec.inv]))
            then
                local scanned = ScanCachedItemClassMask(eid, giLink or link)
                if scanned and scanned > 0 then
                    rec.allowCls = scanned
                elseif scanned == -2 then
                    usable, accOk, reason = false, true, "class"
                end
            end

            if usable and rec.allowCls and rec.allowCls > 0 and playerClass and CLASS_BIT[playerClass] then
                if not hasFlag(rec.allowCls, CLASS_BIT[playerClass]) then
                    usable, accOk, reason = false, true, "class"
                end
            end

            local effInv = (rec.inv and rec.inv > 0) and rec.inv or (giEq and EQLOC_TO_INVID[giEq]) or 0
            if usable and effInv == 14 then
                if not SHIELD_CLASS[playerClass] then
                    usable, accOk, reason = false, true, "shield"
                end
            elseif usable and effInv == 28 then
                local rc = RELIC_CLASS[rec.sub] or (giSubType and LIVE_RELIC_SUB[giSubType])
                if rc and rc ~= playerClass then
                    usable, accOk, reason = false, true, "relic"
                end
            elseif usable and BODY_INVID[effInv] and ((rec.cls == 4 and rec.sub >= 1 and rec.sub <= 4) or (isCached and (rec.cls == 0 or rec.sub == 0) and giSubType and LIVE_ARMOR_SUB[giSubType])) then
                local armSub = (rec.cls == 4 and rec.sub >= 1 and rec.sub <= 4) and rec.sub or LIVE_ARMOR_SUB[giSubType]
                local needSub = CLASS_ARMOR_SUB[playerClass]
                if needSub and armSub and armSub ~= needSub then
                    usable, accOk, reason = false, true, "armor"
                end
            elseif usable and rec.cls == 2 and rec.sub ~= 20 then
                local wepSet = CLASS_WEP_SUB[playerClass]
                if wepSet and not wepSet[rec.sub] then
                    usable, accOk, reason = false, true, "weapon"
                elseif effInv == 22 then
                    local dw = (playerClass == "WARRIOR" or playerClass == "ROGUE" or playerClass == "HUNTER" or playerClass == "DEATHKNIGHT" or playerClass == "DEMONHUNTER")
                    if not dw and type(_G.CanDualWield) == "function" then
                        local okD, resD = pcall(_G.CanDualWield)
                        if okD and resD then dw = true end
                    end
                    if not dw and playerClass == "SHAMAN" then
                        if type(_G.IsSpellKnown) == "function" then
                            dw = (_G.IsSpellKnown(30798) or _G.IsSpellKnown(674)) and true or false
                        else
                            local n = GetSpellInfo(30798) or GetSpellInfo(674)
                            dw = (n ~= nil and GetSpellInfo(n) ~= nil)
                        end
                    end
                    if not dw then
                        usable, accOk, reason = false, true, "weapon"
                    end
                end
            end
        end

        if aCache and (isCached or (rec.statsKnown and rec.allowCls and rec.allowCls > 0) or not usable) then
            aCache[eid] = { usable, accOk, reason }
        elseif aCache and bulkFast and hasDbMeta then
            aCache[eid] = { usable, accOk, reason, true }
        elseif (not useCache) and (not metaHint) and (not usable) and isCached then
            local ac = AP._mem.absorbCache and AP._mem.absorbCache() or nil
            if ac then ac[eid] = { usable, accOk, reason } end
        end
        return usable, accOk, reason
    end
end

-- ============================================================================
-- Module 3: Authoritative Server Status, Progression & Replacement Math
-- ============================================================================
do
    function AP:GetItemServerStatus(itemId, sfxOrLink)
        local eid = AP.ExtractItemId(itemId)
        if not eid then
            return { doneTier = -1, ipTier = nil, ipXp = 0, ipNeed = 0, curPct = 0, remainPct = AP.TIER_PCT[3] or 90 }
        end

        local sfx = 0
        if type(sfxOrLink) == "string" then
            sfx = AP.ExtractSuffix(sfxOrLink)
        elseif type(sfxOrLink) == "number" then
            sfx = sfxOrLink
        end

        local sCache = (sfx == 0) and AP._mem.statusCache() or nil
        if sCache and sCache[eid] then
            return sCache[eid]
        end

        local doneTier = -1
        local ipTier, ipXp, ipNeed = nil, 0, 0

        -- 1. Live server CustomAttuneProgress(entry, sfx)
        local fnProg = rawget(_G, "CustomAttuneProgress")
        if type(fnProg) == "function" then
            local ok, dt, ipt, xp, need = pcall(fnProg, eid, sfx)
            if ok and type(dt) == "number" then
                if dt > doneTier then doneTier = dt end
                ipTier, ipXp, ipNeed = ipt, xp or 0, need or 0
            end
        end

        -- 2. Authoritative server absSufTier via CustomAttuneAbsorbedTier(itemId, sfx) (upd-015)
        local fnAbsTier = rawget(_G, "CustomAttuneAbsorbedTier")
        if type(fnAbsTier) == "function" then
            local ok, at = pcall(fnAbsTier, eid, sfx)
            if ok and type(at) == "number" and at > doneTier then
                doneTier = at
            end
        end

        -- 3. Base absorbed set & O(1) ASMSG_ATC_ZONE absorbed map (for sfx == 0;
        --    skip entry-only fallback on random-suffix items when CustomAttuneAbsorbedTier is live)
        local varTot = rawget(_G, "PrimeAttuneVarTotal")
        local isRandSfx = (type(varTot) == "table" and varTot[eid] ~= nil)
        if sfx == 0 and doneTier < 0 and not (isRandSfx and type(fnAbsTier) == "function") then
            local absSet = rawget(_G, "CustomAttuneAbsorbedSet")
            if (type(absSet) == "table" and absSet[eid]) or AP.serverAbsorbedItems[eid] then
                doneTier = 0
            end
        end

        -- 4. Legacy fallback probe ONLY if neither CustomAttuneProgress nor CustomAttuneAbsorbedTier exists
        if type(fnProg) ~= "function" and type(fnAbsTier) ~= "function" and doneTier < 3 then
            local fnTier = rawget(_G, "CustomAttuneTier")
            if type(fnTier) == "function" then
                for t = 3, math.max(0, doneTier + 1), -1 do
                    local ok, pct = pcall(fnTier, eid, t, sfx)
                    if ok and type(pct) == "number" and pct >= 100 then
                        doneTier = t
                        break
                    end
                end
            end
        end

        local tierPct = AP.TIER_PCT
        local curPct = (doneTier >= 0) and (tierPct[doneTier] or 0) or 0
        local maxPct = tierPct[3] or 90
        local remainPct = (doneTier >= 3) and 0 or math.max(0, maxPct - curPct)
        local isCompleted = (doneTier >= 3)
        local isNew = (doneTier < 0)
        local needsForge = (doneTier >= 0 and doneTier < 3)
        local nextTier = (not isCompleted) and (doneTier + 1) or nil
        local nextStepPct = (nextTier ~= nil) and math.max(0, (tierPct[nextTier] or maxPct) - curPct) or 0

        local res = {
            doneTier = doneTier,
            doneTierName = (doneTier >= 0) and AP.TIER_NAMES[doneTier] or nil,
            ipTier = ipTier,
            ipXp = ipXp,
            ipNeed = ipNeed,
            curPct = curPct,
            maxPct = maxPct,
            remainPct = remainPct,
            newBasePct = isNew and (tierPct[0] or 20) or 0,
            newMaxPct = isNew and maxPct or 0,
            forgeRemainPct = needsForge and remainPct or 0,
            nextTier = nextTier,
            nextStepPct = nextStepPct,
            isNew = isNew,
            needsForge = needsForge,
            isCompleted = isCompleted,
        }
        if sCache and (AP.Data.Items[eid] or doneTier >= 0 or ipTier ~= nil) then
            sCache[eid] = res
        end
        return res
    end

    function AP.IsOnlyHeavyQuest(itemId)
        local eid = AP.ExtractItemId(itemId)
        if not eid then return false end
        local hqCache = AP._mem.heavyQuestCache()
        local cached = hqCache[eid]
        if cached ~= nil then return cached end

        local sCache = AP._mem.sourceCache
        if sCache[eid] then
            local flag = sCache[eid].onlyHeavyQuest and true or false
            hqCache[eid] = flag
            return flag
        end

        local raw = AP.Data and AP.Data.Sources and AP.Data.Sources[eid]
        if type(raw) == "string" and raw ~= "" then
            -- Fast path: if there is no quest record ("4:") anywhere in sources string, it can never be heavy-quest-only
            if raw:sub(1, 2) ~= "4:" and not raw:find(";4:", 1, true) then
                hqCache[eid] = false
                return false
            end
        elseif rawget(_G, "AAS") and _G.AAS[eid] then
            local araw = _G.AAS[eid]
            if araw:sub(1, 2) ~= "4:" and not araw:find(";4:", 1, true) then
                hqCache[eid] = false
                return false
            end
        elseif not AP.serverItemSources[eid] then
            return false
        end

        local srcMeta = AP:GetItemSources(eid)
        local res = srcMeta.onlyHeavyQuest and true or false
        hqCache[eid] = res
        return res
    end

    local function IsQuestCompleted(qid)
        if not qid or qid <= 0 then return false end
        if AP.questCompleted and AP.questCompleted[qid] then return true end
        if type(IsQuestFlaggedCompleted) == "function" then
            local okq, done = pcall(IsQuestFlaggedCompleted, qid)
            if okq and done then return true end
        end
        return false
    end

    local function EnrichQuestEntry(entry, qid, qnTbl, qcTbl, qgTbl, isDoneFn)
        if not qid or qid <= 0 then return end
        local sep = string.char(1)
        local rawChain = qcTbl and qcTbl[qid]
        local chain, pos = { qid }, 1
        if type(rawChain) == "string" and rawChain ~= "" then
            local c, p = strsplit(sep, rawChain)
            local t = {}
            for nn in string.gmatch(c or "", "%d+") do
                local q = tonumber(nn)
                if q then table.insert(t, q) end
            end
            if #t > 0 then chain = t end
            pos = tonumber(p) or 1
        end
        local doneCnt, nextId, nextName = 0, nil, nil
        for _, stepId in ipairs(chain) do
            if isDoneFn(stepId) then
                doneCnt = doneCnt + 1
            elseif not nextId then
                nextId = stepId
                nextName = (qnTbl and qnTbl[stepId]) or ("Задание #" .. stepId)
            end
        end
        entry.qPos = pos
        entry.qChainLen = #chain
        entry.qChainDone = doneCnt
        entry.qNextId = nextId
        entry.qNextName = nextName
        if (#chain) > (entry.qlen or 0) then
            entry.qlen = #chain
        end
        local rawGiver = qgTbl and qgTbl[qid]
        if type(rawGiver) == "string" and rawGiver ~= "" then
            local gn, gf, gc = strsplit(sep, rawGiver)
            entry.qGiver = (gn ~= "" and gn) or nil
            entry.qFaction = (gf ~= "" and gf) or "both"
            entry.qGiverCid = tonumber(gc) or 0
        end
        local startId = chain[1]
        if startId and startId ~= qid and qgTbl and type(qgTbl[startId]) == "string" and qgTbl[startId] ~= "" then
            local fgn, fgf, fgc = strsplit(sep, qgTbl[startId])
            entry.qStartGiver = (fgn ~= "" and fgn) or nil
            entry.qStartFaction = (fgf ~= "" and fgf) or "both"
            entry.qStartCid = tonumber(fgc) or 0
        end
    end

    function AP:GetItemSources(itemId)
        local eid = AP.ExtractItemId(itemId)
        if not eid then return {} end
        local cache = AP._mem.sourceCache
        if cache[eid] then return cache[eid] end

        local parsed, staticList, staticByKey = {}, {}, {}
        local raw = AP.Data and AP.Data.Sources and AP.Data.Sources[eid]
        local topMap = AP.Data and AP.Data.TopMap or {}
        local zonesTbl = AP.Data and AP.Data.Zones or {}
        local creTbl = AP.Data and AP.Data.Creatures or {}
        local qn = rawget(_G, "AttuneAtlasQuestName") or {}
        local qc = rawget(_G, "AttuneAtlasQuest") or {}
        local qg = rawget(_G, "AttuneAtlasQuestGiver") or {}
        local aan = rawget(_G, "AAN") or {}
        local aac = rawget(_G, "AAC") or {}
        local aaz = rawget(_G, "AAZ") or {}

        local minChainLen = 999
        local maxPool = 0
        local bestChance = 0
        local hasEasyDrop = false
        local hasHeavyQuest = false
        local hasVendor = false
        local hasAnyQuest = false
        local questCompletedAny = false
        local bestQuest = nil

        local function registerEntry(entry)
            local st, smp, tz, ch, pool = entry.st, entry.smp, entry.zoneId or 0, entry.chance or 0, entry.pool or 0
            if st == 4 then
                hasAnyQuest = true
                EnrichQuestEntry(entry, smp, qn, qc, qg, IsQuestCompleted)
                local qlen = entry.qlen or 0
                if qlen <= 0 then qlen = 1 end
                if qlen < minChainLen then minChainLen = qlen end
                if qlen >= 5 then hasHeavyQuest = true end
                if IsQuestCompleted(smp) then
                    entry.qDone = true
                    questCompletedAny = true
                end
                if (not bestQuest) or (bestQuest.qDone and not entry.qDone) then
                    bestQuest = entry
                end
            elseif st == 1 then
                if ch > bestChance then bestChance = ch end
                if pool > maxPool then maxPool = pool end
                if ch >= 500 or pool >= 5 or tz == 0 or (zonesTbl[tz] and zonesTbl[tz].exp and zonesTbl[tz].exp > 0) then
                    hasEasyDrop = true
                end
            elseif st == 3 then
                hasVendor = true
            end
            table.insert(parsed, entry)
        end

        if type(raw) == "string" and raw ~= "" then
            for rec in raw:gmatch("[^;]+") do
                local st, smp, z, mp, cnt, ch, qlen, pool =
                    rec:match("^(%d+):(%d+):(%d+):(%d+):(%d+):(%d+):(%d+):(%d+)")
                if st then
                    st = tonumber(st) or 0
                    smp = tonumber(smp) or 0
                    z = tonumber(z) or 0
                    ch = tonumber(ch) or 0
                    qlen = tonumber(qlen) or 0
                    pool = tonumber(pool) or 0
                    local tz = (z > 0 and (topMap[z] or z)) or 0
                    local sName = ""
                    if st == 1 or st == 3 then
                        if creTbl[smp] then
                            sName = creTbl[smp]:match("^([^|]+)") or ""
                        elseif aac[smp] then
                            sName = aac[smp]:match("^([^|]+)") or ""
                        end
                    elseif st == 4 then
                        sName = qn[smp] or aan["4:" .. smp] or ("Задание #" .. smp)
                    else
                        sName = aan[st .. ":" .. smp] or ""
                    end
                    local names = AP.Data.sourceNames and AP.Data.sourceNames[tz]
                    if names then sName = names[smp] or sName end
                    local zName = (tz > 0 and zonesTbl[tz] and zonesTbl[tz].name) or (tz > 0 and aaz[tz]) or ""
                    local itemRec = {
                        st = st, smp = smp, zoneId = tz, rawZoneId = z, mapId = tonumber(mp) or 0,
                        cnt = tonumber(cnt) or 0, chance = ch, qlen = qlen, pool = pool,
                        name = sName, zoneName = zName, qDone = false,
                    }
                    table.insert(staticList, itemRec)
                    if not staticByKey[st .. ":" .. smp] then
                        staticByKey[st .. ":" .. smp] = itemRec
                    end
                end
            end
        end

        local srvSrc = AP.serverItemSources[eid]
        if type(srvSrc) == "table" and #srvSrc > 0 then
            for _, sc in ipairs(srvSrc) do
                local key = (sc.st or 0) .. ":" .. (sc.smp or 0)
                local stMeta = staticByKey[key]
                local tz = (sc.z and sc.z > 0 and (topMap[sc.z] or sc.z)) or 0
                local zName = (sc.zn and sc.zn ~= "" and sc.zn) or (tz > 0 and zonesTbl[tz] and zonesTbl[tz].name) or (tz > 0 and aaz[tz]) or ""
                local sName = (sc.sn and sc.sn ~= "" and sc.sn) or (stMeta and stMeta.name) or ""
                if sName == "" and sc.st == 4 then
                    sName = qn[sc.smp] or aan["4:" .. tostring(sc.smp)] or ("Задание #" .. tostring(sc.smp))
                end
                registerEntry({
                    st = sc.st or 0,
                    smp = sc.smp or 0,
                    zoneId = tz,
                    rawZoneId = sc.z or 0,
                    mapId = sc.mp or 0,
                    cnt = sc.cnt or 0,
                    chance = ((sc.chance or 0) > 0) and sc.chance or (stMeta and stMeta.chance or 0),
                    qlen = (stMeta and stMeta.qlen) or ((sc.st == 4) and 1 or 0),
                    pool = (stMeta and stMeta.pool) or 0,
                    spawns = sc.spawns or 0,
                    x = sc.sx or 0,
                    y = sc.sy or 0,
                    name = sName,
                    zoneName = zName,
                    fromServer = true,
                    qDone = false,
                })
            end
        elseif #staticList > 0 then
            for _, itemRec in ipairs(staticList) do
                registerEntry(itemRec)
            end
        elseif rawget(_G, "AAS") and _G.AAS[eid] then
            for rec in _G.AAS[eid]:gmatch("[^;]+") do
                local st, smp, z, mp, cnt, ch = rec:match("^(%d+):(%d+):(%d+):(%d+):(%d+):(%d+)")
                st = tonumber(st) or 0
                if st > 0 and st ~= 9 then
                    smp = tonumber(smp) or 0
                    z = tonumber(z) or 0
                    local tz = (z > 0 and (topMap[z] or z)) or 0
                    local zName = (tz > 0 and zonesTbl[tz] and zonesTbl[tz].name) or (tz > 0 and aaz[tz]) or ""
                    registerEntry({
                        st = st, smp = smp, zoneId = tz, rawZoneId = z, mapId = tonumber(mp) or 0,
                        cnt = tonumber(cnt) or 0, chance = tonumber(ch) or 0, qlen = (st == 4) and 1 or 0, pool = 0, name = "", zoneName = zName,
                    })
                end
            end
        end

        local out = {
            list = parsed,
            hasServerSources = (type(srvSrc) == "table" and #srvSrc > 0),
            minChainLen = (minChainLen < 999) and minChainLen or 0,
            maxPool = maxPool,
            bestChance = bestChance,
            hasEasyDrop = hasEasyDrop,
            hasVendor = hasVendor,
            hasAnyQuest = hasAnyQuest,
            onlyHeavyQuest = hasAnyQuest and hasHeavyQuest and (not hasEasyDrop) and (not hasVendor) and (minChainLen >= 5),
            questCompletedAny = questCompletedAny,
            bestQuest = bestQuest,
        }
        if #parsed > 0 or AP.Data.Items[eid] then cache[eid] = out end
        return out
    end

    function AP:GetItemInfo(itemId, sfxOrLink, metaHint)
        local eid = AP.ExtractItemId(itemId)
        if not eid then return nil end

        local sfx = (type(sfxOrLink) == "string") and AP.ExtractSuffix(sfxOrLink) or (tonumber(sfxOrLink) or 0)
        local rec = AP.ParseItemRecord(eid)
        local stats, coreSum, armor, hp = AP:GetItemStats(eid, sfxOrLink or sfx, metaHint)
        local status = AP:GetItemServerStatus(eid, sfxOrLink or sfx)
        local usableOnHero, accountOk, cantReason = AP:CanHeroAbsorb(eid, (type(sfxOrLink) == "string") and sfxOrLink or nil, metaHint)
        local srcMeta = AP:GetItemSources(eid)

        local sfxName, giQ, giIlvl, giReq
        if type(GetItemInfo) == "function" then
            if sfx ~= 0 then
                local sLink = (type(sfxOrLink) == "string" and sfxOrLink:find("item:", 1, true)) and sfxOrLink or ("item:" .. eid .. ":0:0:0:0:0:" .. sfx .. ":0")
                local sn, _, gq, gil, greq = GetItemInfo(sLink)
                sfxName, giQ, giIlvl, giReq = sn, gq, gil, greq
            end
            if not sfxName then
                local gn, _, gq, gil, greq = GetItemInfo(eid)
                if not sfxName and sfx == 0 then sfxName = gn end
                giQ = giQ or gq
                giIlvl = giIlvl or gil
                giReq = giReq or greq
            end
        end
        if sfx ~= 0 and (not sfxName or sfxName == "") then
            local cs = AP.GetSeenSuffix(eid, sfx)
            if cs and cs.stats == stats and cs.name and cs.name ~= "" then sfxName = cs.name end
        end

        local effQuality = (rec.quality and rec.quality > 0 and rec.quality) or (giQ and giQ > 0 and giQ) or (metaHint and tonumber(metaHint.quality)) or 0
        local effIlvl = (rec.ilvl and rec.ilvl > 0 and rec.ilvl) or (giIlvl and giIlvl > 0 and giIlvl) or (metaHint and tonumber(metaHint.ilvl)) or 0
        local effReq = (rec.req and rec.req >= 0 and rec.req) or (giReq and giReq >= 0 and giReq) or -1
        local effName = (sfx ~= 0 and sfxName and sfxName ~= "" and sfxName) or rec.name or sfxName or ("Предмет #" .. eid)

        local isNoReqLevel = (effReq >= 0 and effReq <= 1) and (not rec.noAttune) and (effIlvl >= 20 or coreSum > 0)
        local isChest1_79 = (effReq >= 2 and effReq <= 79) and srcMeta.onlyHeavyQuest

        local gainRatioNew = (status.newBasePct or 20) / 100
        local gainRatioMax = (status.maxPct or 90) / 100
        local gainRatioRemain = (status.remainPct or 0) / 100

        return {
            itemId = eid,
            sfx = sfx,
            name = effName,
            quality = effQuality,
            ilvl = effIlvl,
            reqLvl = effReq,
            invType = rec.inv,
            cls = rec.cls,
            sub = rec.sub,
            armor = armor,
            hp = hp,
            stats = stats,
            coreStatsSum = coreSum,
            statsKnown = rec.statsKnown or (coreSum > 0),
            hasRandomSuffix = rec.hasRandomSuffix or (sfx ~= 0),
            isBoE = rec.isBoE,
            faction = rec.fac,
            wrongFaction = (cantReason == "faction"),
            usableOnHero = usableOnHero,
            absorbableOnAccount = accountOk,
            cantReason = cantReason,
            noAttune = rec.noAttune,
            resOnly = rec.resOnly,
            isNoReqLevel = isNoReqLevel,
            isChest1_79 = isChest1_79,
            onlyHeavyQuest = srcMeta.onlyHeavyQuest,
            minQuestChainLen = srcMeta.minChainLen,
            sources = srcMeta.list,
            primaryZone = rec.primaryZone,
            diffMask = rec.diffMask,

            doneTier = status.doneTier,
            doneTierName = status.doneTierName,
            curPct = status.curPct,
            maxPct = status.maxPct,
            remainPct = status.remainPct,
            newBasePct = status.newBasePct,
            forgeRemainPct = status.forgeRemainPct,
            nextTier = status.nextTier,
            nextStepPct = status.nextStepPct,
            isNew = status.isNew,
            needsForge = status.needsForge,
            isCompleted = status.isCompleted,
            ipTier = status.ipTier,
            ipXp = status.ipXp,
            ipNeed = status.ipNeed,

            -- Concrete stat gain projections (weighted by tier % replacement rule)
            immediateNewStats = math.floor(coreSum * gainRatioNew + 0.5),
            fullMaxStats = math.floor(coreSum * gainRatioMax + 0.5),
            remainStats = math.floor(coreSum * gainRatioRemain + 0.5),
            nextStepStats = math.floor(coreSum * ((status.nextStepPct or 0) / 100) + 0.5),
        }
    end
end

-- ============================================================================
-- Module 4: Zone Analysis, Recommendations, No-Req-Level & Bag Scanner
-- ============================================================================
do
    local DIFF_BITS = { [1] = 1, [2] = 2, [3] = 4, [4] = 8 }
    local EXP_STR_TO_NUM = { Classic = 1, Vanilla = 1, TBC = 2, WotLK = 3, MoP = 4 }

    -- Exact difficulty count per zone on WoW Prime 3.3.5a:
    -- Only 3 WotLK raids have 4 modes (10n/25n/10h/25h); 6 WotLK raids have 2 modes (10n/25n).
    -- All Classic & TBC raids and all Classic dungeons have a single difficulty (1).
    local RAID_MAX_DIFFS = {
        [4812] = 4, -- Цитадель Ледяной Короны
        [4722] = 4, -- Испытание крестоносца
        [4987] = 4, -- Рубиновое святилище
        [3456] = 2, -- Наксрамас
        [4273] = 2, -- Ульдуар
        [4603] = 2, -- Склеп Аркавона
        [4500] = 2, -- Око Вечности
        [4493] = 2, -- Обсидиановое святилище
        [2159] = 2, -- Логово Ониксии
    }

    function AP:GetZoneMaxDiffs(zoneId, isRaidHint, expHint)
        local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneId]) or zoneId
        local zMeta = (AP.Data and AP.Data.Zones and AP.Data.Zones[topId]) or {}
        local isRaid
        if zMeta.isRaid ~= nil then
            isRaid = zMeta.isRaid and true or false
        else
            isRaid = (isRaidHint == true)
        end
        local expNum = (zMeta.exp and zMeta.exp > 0) and zMeta.exp or EXP_STR_TO_NUM[expHint] or tonumber(expHint) or 0

        if isRaid then
            return RAID_MAX_DIFFS[topId] or 1
        end
        if expNum == 2 or expNum == 3 then
            return 2
        end
        return 1
    end

    local function InferRuntimeDiffMask(zid, eid, ilvl, isRaid, expNum)
        if not ilvl or ilvl <= 0 then return 0 end
        if isRaid and (expNum == 1 or expNum == 2) then return 1 end
        if isRaid and expNum == 3 then
            if zid == 4812 then
                if (eid >= 50600 and eid <= 50738) or (eid >= 51210 and eid <= 51315) or ilvl >= 277 then return 8 end
                if eid >= 51782 and eid <= 51950 then return 4 end
                if ilvl == 251 or ilvl == 258 then return 1 end
                if ilvl == 264 or ilvl == 271 then return 2 end
            elseif zid == 4987 then
                if ilvl >= 284 then return 8 elseif ilvl == 271 then return 2 else return 1 end
            elseif zid == 4722 then
                if ilvl >= 258 then return 8 elseif ilvl == 245 then return (eid >= 47729) and 4 or 2 else return 1 end
            elseif zid == 4273 then
                return (ilvl >= 226) and 2 or 1
            else
                if ilvl >= 245 or (zid == 3456 and ilvl >= 213) or ((zid == 2159 or zid == 4493 or zid == 4500) and ilvl >= 226) then return 2 end
                return 1
            end
        elseif not isRaid and expNum == 3 then
            if zid == 4723 then return (ilvl >= 219) and 2 or 1 end
            if zid == 4809 or zid == 4813 or zid == 4820 then return (ilvl >= 232) and 2 or 1 end
            return (ilvl >= 200) and 2 or 1
        elseif not isRaid and expNum == 2 then
            return (ilvl >= 115) and 2 or 1
        elseif not isRaid and expNum == 1 then
            return 1
        end
        return 0
    end
    AP.InferRuntimeDiffMask = InferRuntimeDiffMask

    local DIFF_LONG_4 = { [8] = "25 гер", [4] = "10 гер", [2] = "25 об", [1] = "10 об" }
    local DIFF_SHORT_4 = { [8] = "25г", [4] = "10г", [2] = "25о", [1] = "10о" }
    local DIFF_LONG_2R = { [2] = "25 об", [1] = "10 об" }
    local DIFF_SHORT_2R = { [2] = "25о", [1] = "10о" }
    local DIFF_LONG_2D = { [2] = "Героический", [1] = "Обычный" }
    local DIFF_SHORT_2D = { [2] = "Гер", [1] = "Об" }

    function AP:GetItemDiffTag(itemId, zoneIdHint, diffMaskHint, longForm)
        local eid = AP.ExtractItemId(itemId)
        if not eid then return "" end
        local rec = AP.ParseItemRecord(eid)
        local zid = zoneIdHint or (rec and rec.primaryZone) or 0
        local topId = (zid > 0 and AP.Data and AP.Data.TopMap and AP.Data.TopMap[zid]) or zid
        local zMeta = (topId > 0 and AP.Data and AP.Data.Zones and AP.Data.Zones[topId]) or nil
        if not zMeta then return "" end

        local maxDiffs = AP:GetZoneMaxDiffs(topId, zMeta.isRaid, zMeta.exp)
        if maxDiffs <= 1 then return "" end

        local srvItems = AP.serverZoneItems and AP.serverZoneItems[topId]
        local srv = srvItems and srvItems[eid]
        local dMask = tonumber(diffMaskHint) or 0
        if dMask <= 0 then
            dMask = (srv and srv.modeMask and srv.modeMask > 0) and srv.modeMask or (rec and rec.diffMask) or 0
        end
        if dMask <= 0 then
            dMask = InferRuntimeDiffMask(topId, eid, rec and rec.ilvl or 0, zMeta.isRaid, zMeta.exp)
        end
        if dMask <= 0 then return "" end

        if maxDiffs == 2 and dMask >= 4 then
            local clamped = 0
            if (dMask % 2) >= 1 or (dMask % 8) >= 4 then clamped = clamped + 1 end
            if (dMask % 4) >= 2 or (dMask % 16) >= 8 then clamped = clamped + 2 end
            dMask = clamped
        end

        local tbl
        if maxDiffs == 4 then
            tbl = longForm and DIFF_LONG_4 or DIFF_SHORT_4
        elseif zMeta.isRaid then
            tbl = longForm and DIFF_LONG_2R or DIFF_SHORT_2R
        else
            tbl = longForm and DIFF_LONG_2D or DIFF_SHORT_2D
        end

        local bits = { 8, 4, 2, 1 }
        local out = {}
        for _, b in ipairs(bits) do
            if tbl[b] and ((dMask % (b * 2)) >= b) then
                table.insert(out, tbl[b])
            end
        end
        return table.concat(out, "/")
    end

    function AP.IsItemGreenQuality(eid, rec, gQ)
        local q = tonumber(gQ) or 0
        if q <= 0 then
            rec = rec or (eid and AP.ParseItemRecord and AP.ParseItemRecord(eid))
            q = rec and tonumber(rec.quality) or 0
        end
        if q <= 0 then
            if type(GetItemInfo) == "function" and eid then
                local _, _, liveQ = GetItemInfo(eid)
                q = tonumber(liveQ) or 0
            end
        end
        return (q > 0 and q <= 2)
    end

    function AP:GetZoneAnalysis(zoneId, opts)
        AP:IsAttuneReady()
        zoneId = tonumber(zoneId)
        if not zoneId or zoneId <= 0 then return nil end
        opts = opts or {}
        local scope = opts.scope == "account" and "account" or "hero"
        local diffId = tonumber(opts.diffId)
        if diffId and not DIFF_BITS[diffId] then diffId = nil end
        local excludeHeavyQuests = (opts.excludeHeavyQuests ~= false)
        local excludeGreen
        if opts.excludeGreen ~= nil then
            excludeGreen = (opts.excludeGreen == true)
        else
            excludeGreen = (AP:GetSetting("excludeGreen") == true)
        end
        local includeCompletedList = opts.includeItems == true

        local topId = (AP.Data.TopMap and AP.Data.TopMap[zoneId]) or zoneId
        local zMeta = (AP.Data.Zones and AP.Data.Zones[topId]) or {}
        local maxDiffs = AP:GetZoneMaxDiffs(topId, opts.isRaid, opts.exp)
        local isSingleDiff = (maxDiffs == 1)
        local modeAvailable = isSingleDiff or (not diffId) or (diffId <= maxDiffs)
        local effDiffId = (not isSingleDiff) and diffId or nil

        local cacheKey = string.format("%d:%s:%s:%s:%s:%d", topId, scope, tostring(effDiffId or 0), excludeHeavyQuests and "1" or "0", excludeGreen and "1" or "0", maxDiffs)
        local zc = AP._mem.zoneCache()
        if not includeCompletedList and zc[cacheKey] then
            return zc[cacheKey]
        end

        local poolSet = {}

        -- Merge static zone items + live server ASMSG_ATC_ZONE items
        local staticList = AP.Data.ZoneItems and AP.Data.ZoneItems[topId]
        if staticList then
            for _, eid in ipairs(staticList) do
                poolSet[eid] = true
            end
        end
        local srvItems = AP.serverZoneItems[topId]
        if srvItems then
            for eid in pairs(srvItems) do
                poolSet[eid] = true
            end
        end

        local newCount, forgeCount, completedCount, totalPool = 0, 0, 0, 0
        local newImmediateStats, newMaxStats, forgeRemainStats, forgeNextStepStats = 0, 0, 0, 0
        local randNew, randForge, randDone = 0, 0, 0
        local noReqCount, heavyQuestCount, unknownStatsCount = 0, 0, 0
        local ipMeta = { count = 0, bonus = 0, best = nil }
        local forgeByTier = { [0] = 0, [1] = 0, [2] = 0 }
        local statBreakdown = {}
        local newItemsList, forgeItemsList = {}, {}
        local byDiff = {}
        for d = 1, maxDiffs do
            byDiff[d] = {
                total = 0, completed = 0, newCount = 0, forgeCount = 0, inProgressCount = 0, bestProgressPct = 0,
                newMaxStats = 0, forgeRemainStats = 0, remainStats = 0,
                forgeByTier = { [0] = 0, [1] = 0, [2] = 0 },
            }
        end

        local needBit = effDiffId and DIFF_BITS[effDiffId] or nil

        for eid in pairs(poolSet) do
            local srv = srvItems and srvItems[eid]
            local sfx = (srv and srv.suffix) or 0
            local rec = AP.ParseItemRecord(eid)
            local dMask = 1
            if not isSingleDiff then
                dMask = (srv and srv.modeMask and srv.modeMask > 0) and srv.modeMask or rec.diffMask
                if (not dMask or dMask == 0) and zMeta.exp and zMeta.exp > 0 and rec.ilvl > 0 then
                    dMask = InferRuntimeDiffMask(topId, eid, rec.ilvl, zMeta.isRaid, zMeta.exp)
                end
                if maxDiffs == 2 and dMask and dMask >= 4 then
                    -- Clamp stray heroic bits on 2-diff WotLK raids/dungeons to 25n/Heroic bit 2
                    dMask = AP.ClampTwoDiffMask(dMask)
                end
            end

            local matchesDiff = true
            if not modeAvailable then
                matchesDiff = false
            elseif needBit and dMask and dMask > 0 then
                matchesDiff = AP.HasBitMask(dMask, needBit)
            end

            local usable, accOk = AP:CanHeroAbsorb(eid, nil, nil, true)
            local allowed = (scope == "account" and accOk) or (scope == "hero" and usable)

            if allowed then
                local isHeavyQ = AP.IsOnlyHeavyQuest(eid)
                if isHeavyQ then
                    heavyQuestCount = heavyQuestCount + 1
                end
                local skipHeavy = excludeHeavyQuests and isHeavyQ
                local skipGreen = excludeGreen and AP.IsItemGreenQuality(eid, rec)

                if not skipHeavy and not skipGreen then
                    local st = AP:GetItemServerStatus(eid, sfx)
                    local stDone = st.doneTier
                    local stCurPct = st.curPct
                    local stMaxPct = st.maxPct or 90
                    local stRemainPct = st.remainPct or 0
                    local stNewBasePct = st.newBasePct or 20
                    local stNextStepPct = st.nextStepPct or 0
                    local stIsDone = st.isCompleted
                    local stIsNew = st.isNew
                    local stNeedsForge = st.needsForge

                    -- Do not mutate shared statusCache record when overriding from server zone roster
                    if srv and srv.absorbed and stDone < 0 then
                        stDone = 0
                        stCurPct = AP.TIER_PCT[0] or 20
                        stRemainPct = math.max(0, stMaxPct - stCurPct)
                        stIsNew = false
                        stNeedsForge = true
                        stIsDone = false
                        stNextStepPct = math.max(0, (AP.TIER_PCT[1] or 30) - stCurPct)
                    end

                    local isRand = rec.hasRandomSuffix
                    local stats, coreSum = rec.stats, rec.coreSum
                    if sfx ~= 0 and not isRand then stats, coreSum = AP:GetItemStats(eid, sfx) end
                    -- Use one gain for all matching difficulties. A random roll is counted
                    -- but has no predictable numerical gain until a specific item is known.
                    local fixedSum = isRand and 0 or coreSum
                    local gainRatio = (stIsNew and stMaxPct or stRemainPct) / 100
                    local gain = math.floor(fixedSum * gainRatio + 0.5)
                    local isNoReq = (rec.req >= 0 and rec.req <= 1) and (rec.ilvl >= 20 or coreSum > 0)
                    local ipPct = (not stIsDone and st.ipTier ~= nil and (st.ipNeed or 0) > 0)
                        and math.min(99, math.floor(((tonumber(st.ipXp) or 0) / st.ipNeed) * 100 + 0.5))
                        or 0

                    -- Per-difficulty bucket accumulation
                    if dMask and dMask > 0 then
                        for d = 1, maxDiffs do
                            local b = DIFF_BITS[d]
                            local hit = isSingleDiff or AP.HasBitMask(dMask, b)
                            if hit then
                                local bd = byDiff[d]
                                bd.total = bd.total + 1
                                if ipPct > 0 then
                                    bd.inProgressCount = bd.inProgressCount + 1
                                    if ipPct > (bd.bestProgressPct or 0) then bd.bestProgressPct = ipPct end
                                end
                                if stIsDone then
                                    bd.completed = bd.completed + 1
                                elseif stIsNew then
                                    bd.newCount = bd.newCount + 1
                                    bd.newMaxStats = bd.newMaxStats + gain
                                    bd.remainStats = bd.remainStats + gain
                                elseif stNeedsForge then
                                    bd.forgeCount = bd.forgeCount + 1
                                    bd.forgeByTier[stDone] = (bd.forgeByTier[stDone] or 0) + 1
                                    bd.forgeRemainStats = bd.forgeRemainStats + gain
                                    bd.remainStats = bd.remainStats + gain
                                end
                            end
                        end
                    end

                    if matchesDiff then
                        totalPool = totalPool + 1
                        if isNoReq and not stIsDone then
                            noReqCount = noReqCount + 1
                        end
                        if not rec.statsKnown and not isRand then
                            unknownStatsCount = unknownStatsCount + 1
                        end
                        if ipPct > 0 then
                            ipMeta.count = ipMeta.count + 1
                            ipMeta.bonus = ipMeta.bonus + math.floor((ipPct / 100) * math.max(10, coreSum) * 0.25)
                            if (not ipMeta.best) or ipPct > ipMeta.best.pct then
                                ipMeta.best = {
                                    id = eid,
                                    name = rec.name or GetItemInfo(eid) or ("Предмет #" .. eid),
                                    tier = st.ipTier,
                                    tierName = AP.TIER_NAMES[st.ipTier] or "",
                                    pct = ipPct,
                                    xp = st.ipXp or 0,
                                    need = st.ipNeed or 0,
                                }
                            end
                        end

                        if stIsDone then
                            completedCount = completedCount + 1
                            if isRand then randDone = randDone + 1 end
                        elseif stIsNew or stNeedsForge then
                            if stIsNew then
                                newCount = newCount + 1
                                if isRand then randNew = randNew + 1 end
                                newImmediateStats = newImmediateStats + math.floor(fixedSum * (stNewBasePct / 100) + 0.5)
                                newMaxStats = newMaxStats + gain
                            else
                                forgeCount = forgeCount + 1
                                if isRand then randForge = randForge + 1 end
                                forgeByTier[stDone] = (forgeByTier[stDone] or 0) + 1
                                forgeRemainStats = forgeRemainStats + gain
                                forgeNextStepStats = forgeNextStepStats + math.floor(fixedSum * (stNextStepPct / 100) + 0.5)
                            end
                            if not isRand then
                                for sid, sval in pairs(stats) do
                                    if sval > 0 and sid ~= 1 and sid ~= 1000 then
                                        statBreakdown[sid] = (statBreakdown[sid] or 0) + math.floor(sval * gainRatio + 0.5)
                                    end
                                end
                            end
                            if includeCompletedList then
                                local row = { id = eid, sfx = sfx, isRand = isRand, ilvl = rec.ilvl, req = rec.req, diffMask = dMask }
                                if stIsNew then
                                    row.stats, row.gainMax = fixedSum, gain
                                    newItemsList[#newItemsList + 1] = row
                                else
                                    row.tier, row.gainRem = stDone, gain
                                    forgeItemsList[#forgeItemsList + 1] = row
                                end
                            end
                        end
                    end
                end
            end
        end

        local srvZ = AP.serverZones[topId] or AP.serverZones[zoneId]
        local res = {
            zoneId = topId,
            zoneName = (zMeta.name and zMeta.name ~= "" and zMeta.name) or (srvZ and srvZ.name) or ("Зона " .. topId),
            cat = zMeta.cat or 7,
            exp = zMeta.exp or 0,
            isRaid = zMeta.isRaid or false,
            minLvl = zMeta.minL or 0,
            maxLvl = zMeta.maxL or 0,
            scope = scope,
            diffId = diffId,
            maxDiffs = maxDiffs,
            isSingleDiff = isSingleDiff,
            modeAvailable = modeAvailable,

            totalPool = totalPool,
            completedCount = completedCount,
            newCount = newCount,
            newImmediateStats = newImmediateStats,
            newMaxStats = newMaxStats,
            newItems = newItemsList,

            forgeCount = forgeCount,
            forgeRemainStats = forgeRemainStats,
            forgeNextStepStats = forgeNextStepStats,
            forgeByTier = forgeByTier,
            forgeItems = forgeItemsList,

            totalRemainStats = newMaxStats + forgeRemainStats,
            statBreakdown = statBreakdown,

            randomSuffixNew = randNew,
            randomSuffixForge = randForge,
            randomSuffixDone = randDone,
            noReqCount = noReqCount,
            heavyQuestCount = heavyQuestCount,
            unknownStatsCount = unknownStatsCount,
            inProgressCount = ipMeta.count,
            inProgressBonus = ipMeta.bonus,
            bestProgressItem = ipMeta.best,

            byDiff = byDiff,
            serverTotal = srvZ and srvZ.total or nil,
            serverRemain = srvZ and srvZ.remain or nil,
            hasServerZoneRoster = (srvItems ~= nil),
        }

        if not includeCompletedList and (AP.Data.Zones[topId] or srvItems or AP.Data.ZoneItems[topId]) then
            AP._mem.setZoneCache(cacheKey, res)
        end
        return res
    end

    function AP:GetRecommendations(opts)
        opts = opts or {}
        local mode = opts.mode or "new" -- "new" | "forge" | "combined"
        local scope = opts.scope or "hero"
        local limit = opts.limit or 25
        local onlyInstances = opts.onlyInstances == true
        local filterIsRaid = opts.isRaid
        local filterExp = opts.exp
        local filterDiffId = opts.diffId
        local maxPlayerLvl = opts.maxLevel or UnitLevel("player") or 80

        local lockedZones = opts.lockedZones
        local unlockedOnly = (opts.unlockedOnly == true)
        local results = {}
        local zones = AP.Data and AP.Data.Zones or {}
        for zid, zMeta in pairs(zones) do
            if AP.Data.ZoneItems and AP.Data.ZoneItems[zid] then
                local isInst = (zMeta.exp and zMeta.exp > 0) or (zid >= 990001 and zid <= 990006)
                local matchFilter = true
                if filterIsRaid ~= nil and (zMeta.isRaid ~= filterIsRaid) then matchFilter = false end
                if filterExp ~= nil and zMeta.exp ~= filterExp then matchFilter = false end
                local isLocked = (lockedZones and (lockedZones[zid] or (zMeta.name and lockedZones[zMeta.name]))) and true or false
                if unlockedOnly and isLocked then matchFilter = false end
                local levelOk = true
                if zMeta.minL and zMeta.minL > 0 and zMeta.minL > (maxPlayerLvl + 2) then
                    levelOk = false
                end
                local exclHeavy
                if opts.excludeHeavyQuests ~= nil then
                    exclHeavy = (opts.excludeHeavyQuests ~= false)
                else
                    exclHeavy = (AP:GetSetting("excludeHeavyQuests") ~= false)
                end
                local exclGreen
                if opts.excludeGreen ~= nil then
                    exclGreen = (opts.excludeGreen == true)
                else
                    exclGreen = (AP:GetSetting("excludeGreen") == true)
                end
                if matchFilter and (not onlyInstances or isInst) and levelOk then
                    local za = AP:GetZoneAnalysis(zid, { scope = scope, diffId = filterDiffId, excludeHeavyQuests = exclHeavy, excludeGreen = exclGreen })
                    if za and za.modeAvailable ~= false then
                        local fb = za.forgeByTier or {}
                        local nonTit = (za.newCount or 0) + (za.forgeCount or 0)
                        local score = 0
                        if mode == "new" then
                            score = za.newMaxStats + (za.newCount * 10)
                        elseif mode == "forge" then
                            score = za.forgeRemainStats + (za.forgeCount * 10)
                        elseif mode == "wednesday" then
                            local forgeRollVal = (za.newCount or 0) * 140
                                + ((fb[0] or 0) * 100)
                                + ((fb[1] or 0) * 65)
                                + ((fb[2] or 0) * 35)
                            score = forgeRollVal + math.floor((za.totalRemainStats or 0) * 0.65)
                            if score > 0 then
                                if isLocked then
                                    score = math.floor(score * 0.45)
                                elseif not zMeta.isRaid then
                                    -- Dungeons have no daily normal lock and easy heroic resets
                                    score = math.floor(score * 1.35)
                                end
                            end
                        else
                            score = za.totalRemainStats + (nonTit * 10)
                        end
                        if score > 0 and opts.prioritizeInProgress ~= false and (za.inProgressCount or 0) > 0 then
                            score = score + (za.inProgressBonus or 0) + (za.inProgressCount * 25)
                        end
                        if score > 0 then
                            -- Shallow copy so per-call isLocked/recScore never mutates shared zoneCache
                            local row = {}
                            for k, v in pairs(za) do row[k] = v end
                            row.isLocked = isLocked
                            row.nonTitanicCount = nonTit
                            row.recScore = score
                            table.insert(results, row)
                        end
                    end
                end
            end
        end

        table.sort(results, function(a, b)
            if a.recScore ~= b.recScore then return a.recScore > b.recScore end
            return (a.zoneName or "") < (b.zoneName or "")
        end)

        if limit and #results > limit then
            local trimmed = {}
            for i = 1, limit do trimmed[i] = results[i] end
            return trimmed
        end
        return results
    end

    function AP:GetItemEraAndType(itemId, infoHint)
        local info = infoHint or AP:GetItemInfo(itemId)
        local eid = (info and info.itemId) or AP.ExtractItemId(itemId)
        local zonesTbl = AP.Data and AP.Data.Zones or {}
        local topMap = AP.Data and AP.Data.TopMap or {}
        local ilvl = (info and info.ilvl) or 0

        local bestZid = (info and info.primaryZone and info.primaryZone > 0) and (topMap[info.primaryZone] or info.primaryZone) or 0
        local isRaid, isDungeon = false, false

        local function inspectZone(rawZ)
            if not rawZ or rawZ <= 0 then return nil end
            local tz = topMap[rawZ] or rawZ
            local zm = zonesTbl[tz]
            if zm then
                if bestZid == 0 then bestZid = tz end
                if zm.isRaid then
                    isRaid = true
                elseif (zm.exp and zm.exp > 0) or zm.cat == 5 then
                    isDungeon = true
                end
            end
            return zm
        end

        local bestMeta = inspectZone(bestZid)
        if info and info.sources then
            for _, sc in ipairs(info.sources) do
                if sc.zoneId and sc.zoneId > 0 then
                    local zm = inspectZone(sc.zoneId)
                    if (not bestMeta) and zm then
                        bestMeta = zm
                        bestZid = topMap[sc.zoneId] or sc.zoneId
                    elseif bestMeta and (not bestMeta.exp or bestMeta.exp == 0) and zm and zm.exp and zm.exp > 0 then
                        bestMeta = zm
                        bestZid = topMap[sc.zoneId] or sc.zoneId
                    end
                end
            end
        end

        local itemExp = 1
        if bestMeta and bestMeta.exp and bestMeta.exp > 0 then
            itemExp = bestMeta.exp
        elseif ilvl >= 166 then
            itemExp = 3
        elseif ilvl >= 85 then
            itemExp = 2
        elseif bestMeta then
            if bestMeta.cat == 3 or bestMeta.cat == 7 then
                itemExp = 3
            elseif bestMeta.cat == 4 then
                itemExp = 2
            else
                itemExp = 1
            end
        end

        return itemExp, isRaid, isDungeon, bestZid
    end

    function AP:GetNoReqLevelItems(opts)
        opts = opts or {}
        local scope = opts.scope or "hero"
        local includeCompleted = opts.includeCompleted == true
        local filterExp = opts.exp
        local filterIsRaid = opts.isRaid
        local onlyWorld = (opts.onlyWorld == true)
        local onlyInst = (opts.onlyInst == true)
        local filterZoneId = tonumber(opts.zoneId)
        if filterZoneId and filterZoneId > 0 then
            filterZoneId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[filterZoneId]) or filterZoneId
        else
            filterZoneId = nil
        end
        local searchQ = (opts.searchText and opts.searchText ~= "") and AP.Norm(opts.searchText) or nil
        local lockedZones = opts.lockedZones
        local unlockedOnly = (opts.unlockedOnly == true)
        local exclHeavy = (opts.excludeHeavyQuests == true)
        local exclGreen
        if opts.excludeGreen ~= nil then
            exclGreen = (opts.excludeGreen == true)
        else
            exclGreen = (AP:GetSetting("excludeGreen") == true)
        end
        local items = AP.Data and AP.Data.Items or {}
        local zonesTbl = AP.Data and AP.Data.Zones or {}

        local cached = AP._mem.getNoReqCache()
        if not cached then
            cached = {}
            for eid in pairs(items) do
                local rec = AP.ParseItemRecord(eid)
                if rec.req >= 0 and rec.req <= 1 and not rec.noAttune and (rec.ilvl >= 20 or rec.coreSum > 0) then
                    table.insert(cached, eid)
                end
            end
            AP._mem.setNoReqCache(cached)
        end

        local newList, forgeList, doneCount = {}, {}, 0
        for _, eid in ipairs(cached) do
            local usable, accOk = AP:CanHeroAbsorb(eid, nil, nil, true)
            local ok = (scope == "account") and accOk or usable
            if ok then
                local info = AP:GetItemInfo(eid)
                if info then
                    local iExp, iRaid, iDung, iZid = AP:GetItemEraAndType(eid, info)
                    local rZid = (iZid and iZid > 0) and iZid or info.primaryZone
                    local zMeta = (rZid and rZid > 0) and zonesTbl[rZid] or nil
                    info.itemExp = iExp
                    info.zoneIsRaid = iRaid
                    info.zoneIsDungeon = iDung
                    info.resolvedZone = rZid
                    info.isInstanceZone = (rZid and rZid > 0) and AP:IsZoneInstance(rZid) or false
                    info.zoneName = (zMeta and zMeta.name) or nil

                    local pass = true
                    if filterExp ~= nil and iExp ~= filterExp then pass = false end
                    if pass and onlyWorld and (iRaid or iDung) then pass = false end
                    if pass and onlyInst and not info.isInstanceZone then pass = false end
                    if pass and filterIsRaid == true and not iRaid then pass = false end
                    if pass and filterIsRaid == false and not iDung then pass = false end
                    if pass and filterZoneId then
                        local zHit = (rZid == filterZoneId)
                        if not zHit and info.sources then
                            for _, sc in ipairs(info.sources) do
                                if sc.zoneId == filterZoneId then zHit = true; break end
                            end
                        end
                        if not zHit then pass = false end
                    end
                    if pass and searchQ and searchQ ~= "" then
                        local nItem = AP.Norm(info.name or "")
                        local nZone = AP.Norm(info.zoneName or "")
                        if not (nItem:find(searchQ, 1, true) or nZone:find(searchQ, 1, true)) then
                            pass = false
                        end
                    end
                    if pass and exclHeavy and info.onlyHeavyQuest then pass = false end
                    if pass and exclGreen and AP.IsItemGreenQuality(eid, nil, info.quality) then pass = false end
                    if pass and unlockedOnly and lockedZones and rZid and lockedZones[rZid] then
                        pass = false
                    end

                    if pass then
                        if info.isCompleted then
                            doneCount = doneCount + 1
                            if includeCompleted then table.insert(forgeList, info) end
                        elseif info.isNew then
                            table.insert(newList, info)
                        elseif info.needsForge then
                            table.insert(forgeList, info)
                        end
                    end
                end
            end
        end

        local function byValDesc(a, b)
            if a.coreStatsSum ~= b.coreStatsSum then return a.coreStatsSum > b.coreStatsSum end
            if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end
            return a.itemId < b.itemId
        end
        table.sort(newList, byValDesc)
        table.sort(forgeList, byValDesc)

        return {
            newItems = newList,
            forgeItems = forgeList,
            completedCount = doneCount,
            totalCount = #newList + #forgeList + doneCount,
        }
    end

    local function GetZonePoolLookup(zoneId)
        if not zoneId then return nil end
        local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneId]) or zoneId
        local set = {}
        local zi = AP.Data and AP.Data.ZoneItems and AP.Data.ZoneItems[topId]
        if zi then
            for _, eid in ipairs(zi) do set[eid] = true end
        end
        local sz = AP.serverZoneItems and AP.serverZoneItems[topId]
        if sz then
            for eid in pairs(sz) do set[eid] = true end
        end
        return set
    end

    function AP:IsItemBlacklisted(itemId, tier)
        local eid = AP.ExtractItemId(itemId)
        if not eid then return false end
        local as = AP.autoSwap
        local bl = as and as.blacklist
        local blByE = as and as.blacklistByEntry
        if tier ~= nil then
            if bl and (bl[eid .. ":" .. tier] or bl[eid .. ":-1"]) then return true end
        elseif blByE and blByE[eid] then
            return true
        end
        local extLock = rawget(_G, "CustomAttuneAutoSwapLock")
        local extBl = extLock and extLock.bl
        if extBl then
            if tier ~= nil and extBl[eid .. ":" .. tier] then return true end
            if tier == nil then
                for t = 0, 3 do
                    if extBl[eid .. ":" .. t] then return true end
                end
            end
        end
        return false
    end

    function AP:GetAutoSwapSummary()
        local as = AP.autoSwap or {}
        local blCount = 0
        for _ in pairs(as.blacklist or {}) do blCount = blCount + 1 end
        return {
            on = as.on,
            groupMask = as.groupMask,
            qualMask = as.qualMask,
            orderWorst = as.orderWorst,
            boeAllowed = as.boeAllowed,
            unlocked = as.unlocked,
            sellMask = as.sellMask,
            srcMask = as.srcMask,
            confirm = as.confirm,
            active = as.active,
            blacklistCount = blCount,
        }
    end

    local function ScanContainerSlot(res, whereLabel, bag, slot, link, instTier)
        if not link then return end
        local eid = AP.ExtractItemId(link)
        if not eid then return end
        local usable, accOk = AP:CanHeroAbsorb(eid, link)
        if not (usable or accOk) then return end
        local info = AP:GetItemInfo(eid, link)
        if not info then return end

        local itemTier = instTier
        if itemTier == nil then
            if whereLabel == "equip" then
                itemTier = AP.forgeEquip[slot]
                if itemTier == nil and not AP.forgeMapLoaded then itemTier = AP.forgeByEntry[eid] end
            elseif whereLabel == "bag" then
                itemTier = AP.forgeBag[bag] and AP.forgeBag[bag][slot]
                if itemTier == nil and not AP.forgeMapLoaded then itemTier = AP.forgeByEntry[eid] end
            else
                if whereLabel == "bank" then
                    itemTier = AP.forgeBag[bag] and AP.forgeBag[bag][slot]
                    if itemTier == nil and bag == -1 and slot then
                        itemTier = AP.forgeEquip[38 + slot]
                    end
                end
                if itemTier == nil and (whereLabel ~= "bank" or not AP.forgeMapLoaded) then
                    itemTier = AP.forgeByEntry[eid]
                end
            end
        end
        itemTier = itemTier or 0

        info.bag = bag
        info.slot = slot
        info.where = whereLabel
        info.link = link
        info.instanceTier = itemTier
        info.instanceTierName = AP.TIER_NAMES[itemTier] or AP.TIER_NAMES[0]
        info.isBlacklisted = AP:IsItemBlacklisted(eid, itemTier)
        local tierPct = AP.TIER_PCT
        local instPct = tierPct[itemTier] or 20
        info.canGainNow = usable and (not info.isCompleted) and (itemTier > info.doneTier)
        if info.canGainNow then
            info.gainNowPct = math.max(0, instPct - (info.curPct or 0))
            info.gainNowStats = math.floor((info.coreStatsSum or 0) * (info.gainNowPct / 100) + 0.5)
        else
            info.gainNowPct = 0
            info.gainNowStats = 0
        end

        if info.isCompleted then
            table.insert(res.completedItems, info)
        elseif info.isNew then
            table.insert(res.newItems, info)
        else
            table.insert(res.forgeItems, info)
        end
        if info.canGainNow then
            table.insert(res.readyToAbsorb, info)
        end
    end

    function AP:GetBagItemsStatus(includeBankAndEquip)
        local res = { newItems = {}, forgeItems = {}, completedItems = {}, readyToAbsorb = {} }
        if includeBankAndEquip ~= false then
            for slot = 1, 19 do
                local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
                if link then ScanContainerSlot(res, "equip", nil, slot, link, AP.forgeEquip[slot]) end
            end
        end
        for bag = 0, 4 do
            local slots = (GetContainerNumSlots and GetContainerNumSlots(bag)) or 0
            for slot = 1, slots do
                local link = GetContainerItemLink and GetContainerItemLink(bag, slot)
                if link then ScanContainerSlot(res, "bag", bag, slot, link, nil) end
            end
        end
        if includeBankAndEquip ~= false and _G.BankFrame and _G.BankFrame:IsShown() then
            for _, bag in ipairs({ -1, 5, 6, 7, 8, 9, 10, 11 }) do
                local slots = (GetContainerNumSlots and GetContainerNumSlots(bag)) or 0
                for slot = 1, slots do
                    local link = GetContainerItemLink and GetContainerItemLink(bag, slot)
                    if link then ScanContainerSlot(res, "bank", bag, slot, link, nil) end
                end
            end
        end
        return res
    end

    function AP:GetOwnedUpgradeCandidates(zoneIdFilter, includeNeedsForge)
        local st = AP:GetBagItemsStatus(true)
        local zonePool = zoneIdFilter and GetZonePoolLookup(zoneIdFilter) or nil
        local topFilter = (zoneIdFilter and AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneIdFilter]) or zoneIdFilter
        local out = {}
        local seenOwned = {}
        local function AddBagStatusList(list)
            for _, info in ipairs(list or {}) do
                if (not zonePool) or zonePool[info.itemId] or info.primaryZone == topFilter then
                    local okKey = (info.where or "") .. ":" .. tostring(info.bag or "") .. ":" .. tostring(info.slot or "") .. ":" .. tostring(info.itemId or 0)
                    if not seenOwned[okKey] then
                        seenOwned[okKey] = true
                        if not info.canGainNow then
                            info.needsForgeUpgrade = true
                        end
                        table.insert(out, info)
                    end
                end
            end
        end
        AddBagStatusList(st.readyToAbsorb)
        if includeNeedsForge then
            for _, bucket in ipairs({ st.newItems, st.forgeItems }) do
                for _, info in ipairs(bucket or {}) do
                    if (not info.isCompleted) and (info.usableOnHero ~= false) then
                        AddBagStatusList({ info })
                    end
                end
            end
        end
        local function PushExternal(whereLabel, bag, slot, dbId, eid, link, xTier, cntVal, dspReq)
            if not eid then return end
            if zonePool and not zonePool[eid] then return end
            local usable = AP:CanHeroAbsorb(eid, link)
            if not usable then return end
            local info = AP:GetItemInfo(eid, link)
            local pTier = xTier or 0
            if info and (not info.isCompleted) and ((pTier > info.doneTier) or includeNeedsForge) then
                local gPct = AP.TIER_PCT[pTier] or 20
                local canNow = (pTier > info.doneTier)
                info.where = whereLabel
                info.bag = bag
                info.slot = slot
                info.dbId = dbId
                info.count = cntVal or 1
                info.dspReq = dspReq or 0
                info.link = link
                info.instanceTier = pTier
                info.instanceTierName = AP.TIER_NAMES[pTier] or ""
                info.isBlacklisted = AP:IsItemBlacklisted(eid, pTier)
                info.canGainNow = canNow
                info.needsForgeUpgrade = not canNow
                info.gainNowPct = canNow and math.max(0, gPct - (info.curPct or 0)) or 0
                info.gainNowStats = canNow and math.floor((info.coreStatsSum or 0) * (info.gainNowPct / 100) + 0.5) or 0
                table.insert(out, info)
            end
        end
        if _G.GuildBankFrame and _G.GuildBankFrame:IsShown() and type(GetGuildBankItemLink) == "function" then
            for tab, slots in pairs(AP.forgeGuild or {}) do
                for slot, gTier in pairs(slots) do
                    local link = GetGuildBankItemLink(tab, slot)
                    if link then
                        PushExternal("guild", tab, slot, nil, AP.ExtractItemId(link), link, gTier, 1, 0)
                    end
                end
            end
        end
        local seenPetDb = {}
        local pl = rawget(_G, "PRIME_PetLoot")
        if pl and type(pl.items) == "table" then
            for _, it in pairs(pl.items) do
                if type(it) == "table" and it.itemId and it.itemId > 0 then
                    if it.dbId then seenPetDb[it.dbId] = true end
                    local lk = "item:" .. it.itemId .. ":0:0:0:0:0:" .. (it.sfx or 0)
                    PushExternal("petloot", nil, nil, it.dbId, it.itemId, lk, it.forgeTier or 0, it.count or 1, it.dspReq or 0)
                end
            end
        end
        for dbId, it in pairs(AP.petLootItems or {}) do
            if not seenPetDb[dbId] and it.itemId and it.itemId > 0 then
                local lk = "item:" .. it.itemId .. ":0:0:0:0:0:" .. (it.sfx or 0)
                PushExternal("petloot", nil, nil, dbId, it.itemId, lk, it.forgeTier or 0, it.count or 1, it.dspReq or 0)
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

    local bankBags = { -1, 5, 6, 7, 8, 9, 10, 11 }

    -- Stop on the first truthy result. Only the open bank has usable links.
    local function VisitBag(bag, isBank, visit)
        for slot = 1, GetContainerNumSlots(bag) or 0 do
            local link = GetContainerItemLink(bag, slot)
            if link then
                local result = visit(link, bag, slot, isBank)
                if result then return result end
            end
        end
    end

    function AP.VisitInventoryLinks(visit)
        if type(GetContainerNumSlots) ~= "function" or type(GetContainerItemLink) ~= "function" then return end
        for bag = 0, 4 do
            local result = VisitBag(bag, false, visit)
            if result then return result end
        end
        if BankFrame and BankFrame:IsShown() then
            for _, bag in ipairs(bankBags) do
                local result = VisitBag(bag, true, visit)
                if result then return result end
            end
        end
    end

    function AP:BuildOwnedItemsIndex()
        local byEid = {}
        local byEidSfx = {}
        local function Mark(eid, rp, label)
            if not eid or eid <= 0 then return end
            if not byEid[eid] then byEid[eid] = label end
            rp = tonumber(rp) or 0
            if rp ~= 0 then
                local k = eid .. ":" .. rp
                if not byEidSfx[k] then byEidSfx[k] = label end
            end
        end
        if type(GetInventoryItemLink) == "function" then
            for slot = 1, 19 do
                local lk = GetInventoryItemLink("player", slot)
                if lk then
                    Mark(AP.ExtractItemId(lk), AP.ExtractSuffix(lk), "Надето")
                end
            end
        end
        AP.VisitInventoryLinks(function(link, _, _, isBank)
            Mark(AP.ExtractItemId(link), AP.ExtractSuffix(link), isBank and "Банк" or "Сумки")
        end)
        local function GetActiveIBItems()
            local pib = rawget(_G, "PRIME_ItemBank")
            local ss = AP.serverSync
            return (type(pib) == "table" and type(pib.items) == "table" and #pib.items > 0 and pib.items)
                or (type(ss) == "table" and type(ss.ib) == "table" and ss.ib.items) or nil
        end

        local function MarkWhereTable(wh)
            if type(wh) ~= "table" then return end
            if type(wh.ib) == "table" then
                for eid, cnt in pairs(wh.ib) do if (cnt or 0) > 0 then Mark(eid, 0, "Банк вещей") end end
            end
            if type(wh.bk) == "table" then
                for eid, cnt in pairs(wh.bk) do if (cnt or 0) > 0 then Mark(eid, 0, "Банк") end end
            end
            if type(wh.pl) == "table" then
                for eid, cnt in pairs(wh.pl) do if (cnt or 0) > 0 then Mark(eid, 0, "Сборщик") end end
            end
        end

        local ibItems = GetActiveIBItems()
        if type(ibItems) == "table" then
            for _, it in ipairs(ibItems) do
                if type(it) == "table" and it.entry then
                    local itRp = tonumber(it.suffix) or (it.link and AP.ExtractSuffix(it.link)) or 0
                    Mark(it.entry, itRp, "Банк вещей")
                end
            end
        end
        MarkWhereTable(rawget(_G, "PRIME_WhereItems"))
        local ss = AP.serverSync
        if type(ss) == "table" then MarkWhereTable(ss.wh) end
        local pl = rawget(_G, "PRIME_PetLoot")
        if type(pl) == "table" and type(pl.items) == "table" then
            for _, it in pairs(pl.items) do
                if type(it) == "table" and it.itemId then
                    Mark(it.itemId, tonumber(it.sfx) or 0, "Сборщик")
                end
            end
        end
        for _, it in pairs(AP.petLootItems or {}) do
            if type(it) == "table" and it.itemId then
                Mark(it.itemId, tonumber(it.sfx) or 0, "Сборщик")
            end
        end
        return { byEid = byEid, byEidSfx = byEidSfx }
    end

    local function GetItemCountWhere(eid)
        if type(GetItemCount) ~= "function" then return false, nil end
        if (GetItemCount(eid, false) or 0) > 0 then return true, "Сумки/Надето" end
        if (GetItemCount(eid, true) or 0) > 0 then return true, "Банк" end
        return false, nil
    end

    local function MatchWhereTable(wh, eid)
        if type(wh) ~= "table" then return false, nil end
        if type(wh.ib) == "table" and (wh.ib[eid] or 0) > 0 then return true, "Банк вещей" end
        if type(wh.bk) == "table" and (wh.bk[eid] or 0) > 0 then return true, "Банк" end
        if type(wh.pl) == "table" and (wh.pl[eid] or 0) > 0 then return true, "Сборщик" end
        return false, nil
    end

    function AP:GetItemOwnedWhere(itemId, randProp, ownedIndex)
        local eid = AP.ExtractItemId(itemId)
        if not eid then return false, nil end
        local rp = tonumber(randProp) or 0
        if type(ownedIndex) == "table" then
            if rp ~= 0 then
                local w = ownedIndex.byEidSfx and ownedIndex.byEidSfx[eid .. ":" .. rp]
                if w then return true, w end
                return false, nil
            end
            local w = ownedIndex.byEid and ownedIndex.byEid[eid]
            if w then return true, w end
            return GetItemCountWhere(eid)
        end
        if rp ~= 0 then
            -- Random-suffix items are distinct attunement entries per (eid, randProp): check exact suffix!
            if type(GetInventoryItemLink) == "function" then
                for slot = 1, 19 do
                    local lk = GetInventoryItemLink("player", slot)
                    if lk and AP.ExtractItemId(lk) == eid and AP.ExtractSuffix(lk) == rp then
                        return true, "Надето"
                    end
                end
            end
            local location = AP.VisitInventoryLinks(function(link, _, _, isBank)
                if AP.ExtractItemId(link) == eid and AP.ExtractSuffix(link) == rp then
                    return isBank and "Банк" or "Сумки"
                end
            end)
            if location then return true, location end
            local pib = rawget(_G, "PRIME_ItemBank")
            local ss = AP.serverSync
            local ibItems = (type(pib) == "table" and type(pib.items) == "table" and #pib.items > 0 and pib.items)
                or (type(ss) == "table" and type(ss.ib) == "table" and ss.ib.items) or nil
            if type(ibItems) == "table" then
                for _, it in ipairs(ibItems) do
                    if type(it) == "table" and it.entry == eid then
                        local itRp = tonumber(it.suffix) or (it.link and AP.ExtractSuffix(it.link)) or 0
                        if itRp == rp then return true, "Банк вещей" end
                    end
                end
            end
            local pl = rawget(_G, "PRIME_PetLoot")
            if type(pl) == "table" and type(pl.items) == "table" then
                for _, it in pairs(pl.items) do
                    if type(it) == "table" and it.itemId == eid and (tonumber(it.sfx) or 0) == rp then
                        return true, "Сборщик"
                    end
                end
            end
            for _, it in pairs(AP.petLootItems or {}) do
                if type(it) == "table" and it.itemId == eid and (tonumber(it.sfx) or 0) == rp then
                    return true, "Сборщик"
                end
            end
            return false, nil
        end
        local okCnt, cntLbl = GetItemCountWhere(eid)
        if okCnt then return true, cntLbl end
        local ss = AP.serverSync
        local okWh, whLbl = MatchWhereTable(rawget(_G, "PRIME_WhereItems"), eid)
        if okWh then return true, whLbl end
        if type(ss) == "table" then
            local okSwh, swhLbl = MatchWhereTable(ss.wh, eid)
            if okSwh then return true, swhLbl end
            if type(ss.ib) == "table" and type(ss.ib.items) == "table" then
                for _, it in ipairs(ss.ib.items) do
                    if type(it) == "table" and it.entry == eid then
                        return true, "Банк вещей"
                    end
                end
            end
        end
        local pib = rawget(_G, "PRIME_ItemBank")
        if type(pib) == "table" and type(pib.items) == "table" then
            for _, it in ipairs(pib.items) do
                if type(it) == "table" and it.entry == eid then
                    return true, "Банк вещей"
                end
            end
        end
        local pl = rawget(_G, "PRIME_PetLoot")
        if type(pl) == "table" and type(pl.items) == "table" then
            for _, it in pairs(pl.items) do
                if type(it) == "table" and it.itemId == eid then
                    return true, "Сборщик"
                end
            end
        end
        for _, it in pairs(AP.petLootItems or {}) do
            if type(it) == "table" and it.itemId == eid then
                return true, "Сборщик"
            end
        end
        return false, nil
    end

    -- Recipe / Profession helpers for safe unlearned-recipe auction scanning & auto-buy
    do
        local RECIPE_SUB_INFO = {
            [1]  = { name = "Кожевничество",   short = "Кож." },
            [2]  = { name = "Портняжное дело", short = "Портн." },
            [3]  = { name = "Инженерное дело", short = "Инж." },
            [4]  = { name = "Кузнечное дело",  short = "Кузн." },
            [5]  = { name = "Кулинария",       short = "Кулин." },
            [6]  = { name = "Алхимия",         short = "Алхим." },
            [7]  = { name = "Первая помощь",   short = "П.пом." },
            [8]  = { name = "Наложение чар",   short = "Чар." },
            [9]  = { name = "Рыбная ловля",    short = "Рыб." },
            [10] = { name = "Ювелирное дело",  short = "Ювел." },
            [11] = { name = "Начертание",      short = "Начерт." },
        }
        local PROF_NAME_TO_SUB = {
            ["кожевничество"] = 1, ["leatherworking"] = 1,
            ["портняжное дело"] = 2, ["tailoring"] = 2,
            ["инженерное дело"] = 3, ["engineering"] = 3,
            ["кузнечное дело"] = 4, ["blacksmithing"] = 4,
            ["кулинария"] = 5, ["cooking"] = 5,
            ["алхимия"] = 6, ["alchemy"] = 6,
            ["первая помощь"] = 7, ["first aid"] = 7,
            ["наложение чар"] = 8, ["enchanting"] = 8,
            ["рыбная ловля"] = 9, ["fishing"] = 9,
            ["ювелирное дело"] = 10, ["jewelcrafting"] = 10,
            ["начертание"] = 11, ["inscription"] = 11,
        }
        local recipeScanCache = {}
        local recipeTip

        local function EnsureRecipeScanTip()
            if not recipeTip and type(CreateFrame) == "function" then
                recipeTip = CreateFrame("GameTooltip", "AP_RecipeScanTip", UIParent, "GameTooltipTemplate")
                if recipeTip and recipeTip.SetOwner then
                    recipeTip:SetOwner(UIParent, "ANCHOR_NONE")
                end
            end
            return recipeTip
        end

        function AP:InvalidateRecipeKnownCache()
            recipeScanCache = {}
        end

        function AP:GetPlayerProfessions()
            local bySub = {}
            local list = {}
            local subOrder = {}
            if type(GetNumSkillLines) == "function" and type(GetSkillLineInfo) == "function" then
                local n = tonumber((GetNumSkillLines())) or 0
                for i = 1, n do
                    local skName, isHdr, _, skRank, _, skMod, skMax = GetSkillLineInfo(i)
                    if not isHdr and type(skName) == "string" and skName ~= "" then
                        local norm = AP.Norm and AP.Norm(skName) or skName:lower()
                        local sub = PROF_NAME_TO_SUB[norm]
                        if sub and not bySub[sub] then
                            local meta = RECIPE_SUB_INFO[sub]
                            local baseRank = tonumber(skRank) or 0
                            local effRank = baseRank + (tonumber(skMod) or 0)
                            local rec = {
                                sub = sub,
                                name = meta and meta.name or skName,
                                short = meta and meta.short or skName,
                                rank = effRank,
                                baseRank = baseRank,
                                maxRank = tonumber(skMax) or 0,
                            }
                            bySub[sub] = rec
                            list[#list + 1] = rec
                            subOrder[#subOrder + 1] = sub
                        end
                    end
                end
            end
            table.sort(subOrder)
            return { bySub = bySub, list = list, subs = subOrder, count = #list }
        end

        local function ScanRecipeTooltip(eid, link)
            eid = tonumber(eid)
            if not eid or eid <= 0 then return nil end
            if recipeScanCache[eid] ~= nil then
                return recipeScanCache[eid]
            end
            local tip = EnsureRecipeScanTip()
            if not tip or type(tip.SetHyperlink) ~= "function" then return nil end
            tip:SetOwner(UIParent, "ANCHOR_NONE")
            if tip.ClearLines then tip:ClearLines() end
            local ok = pcall(tip.SetHyperlink, tip, link or ("item:" .. eid))
            if not ok then
                if tip.Hide then tip:Hide() end
                return nil
            end
            local n = (tip.NumLines and tip:NumLines()) or 0
            if n < 2 then
                if tip.Hide then tip:Hide() end
                return nil
            end
            local knownPhrase = type(_G.ITEM_SPELL_KNOWN) == "string" and _G.ITEM_SPELL_KNOWN ~= "" and AP.Norm(_G.ITEM_SPELL_KNOWN) or nil
            local res = {
                known = false,
                teaches = false,
                bop = false,
                reqProfSub = nil,
                reqProfName = nil,
                reqSkill = 0,
                reqCharLevel = 0,
                redSkillReq = false,
                redLevelReq = false,
                redOtherReq = false,
                hasLines = true,
            }
            local inCraftedPreview = false
            for i = 1, n do
                local fl = rawget(_G, "AP_RecipeScanTipTextLeft" .. i)
                local txt = fl and fl.GetText and fl:GetText()
                if txt and txt ~= "" then
                    local norm = AP.Norm and AP.Norm(txt) or txt:lower()
                    local isRed = false
                    if fl.GetTextColor then
                        local cr, cg, cb = fl:GetTextColor()
                        if cr and cg and cb and cr >= 0.80 and cg <= 0.35 and cb <= 0.35 then
                            isRed = true
                        end
                    end
                    -- Check "Already known" across all lines (Blizzard may place it before or after preview)
                    if (knownPhrase and norm == knownPhrase) or norm == "уже известно" or norm == "already known" then
                        res.known = true
                    end
                    if not inCraftedPreview then
                        local isTeachLine = norm:find("обучает", 1, true) or norm:find("teaches", 1, true)
                           or norm:find("^использование", 1, false) or norm:find("^use ", 1, false)
                        if isTeachLine then
                            res.teaches = true
                            inCraftedPreview = true
                        else
                            if norm:find("персональным при получении", 1, true) or norm:find("binds when picked up", 1, true) then
                                res.bop = true
                            end
                            -- Parse "Требуется: Кузнечное дело (300)" / "Requires Blacksmithing (300)" / "Требуется уровень: 75"
                            local reqProfMatched = false
                            if norm:find("требуется", 1, true) or norm:find("requires", 1, true) then
                                for pKey, pSub in pairs(PROF_NAME_TO_SUB) do
                                    if norm:find(pKey, 1, true) then
                                        res.reqProfSub = pSub
                                        res.reqProfName = RECIPE_SUB_INFO[pSub] and RECIPE_SUB_INFO[pSub].name or pKey
                                        local num = tonumber(txt:match("%((%d+)%)")) or tonumber(norm:match("(%d+)")) or 0
                                        res.reqSkill = num
                                        reqProfMatched = true
                                        if isRed then
                                            if num > 0 then
                                                res.redSkillReq = true
                                            else
                                                -- Red profession line with NO skill number (e.g. "Требуется: Гоблинское инженерное дело")
                                                res.redOtherReq = true
                                            end
                                        end
                                        break
                                    end
                                end
                                if not reqProfMatched then
                                    if norm:find("уровень", 1, true) or norm:find("level", 1, true) then
                                        local clvl = tonumber(norm:match("(%d+)")) or 0
                                        if clvl > 0 then res.reqCharLevel = clvl end
                                        if isRed then res.redLevelReq = true end
                                    elseif isRed then
                                        -- Red requirement (reputation, specialization, faction, class, race)
                                        res.redOtherReq = true
                                    end
                                end
                            elseif isRed and (norm:find("^классы", 1, false) or norm:find("^расы", 1, false) or norm:find("^classes", 1, false) or norm:find("^races", 1, false)) then
                                res.redOtherReq = true
                            end
                        end
                    end
                end
            end
            if tip.Hide then tip:Hide() end
            recipeScanCache[eid] = res
            return res
        end

        function AP:InspectRecipeTooltip(eid, link)
            return ScanRecipeTooltip(eid, link)
        end

        function AP:IsRecipeItem(eid, link, extra)
            if type(extra) == "table" then
                if tonumber(extra.class) == 9 then return true end
                if type(extra.primeRow) == "table" and tonumber(extra.primeRow.class) == 9 then return true end
            end
            eid = AP.ExtractItemId(eid)
            if not eid then return false end
            if type(GetItemInfo) == "function" then
                local _, _, _, _, _, iType = GetItemInfo(link or eid)
                if not iType then _, _, _, _, _, iType = GetItemInfo(eid) end
                if type(iType) == "string" and iType ~= "" then
                    local norm = AP.Norm and AP.Norm(iType) or iType:lower()
                    if norm == "рецепты" or norm == "рецепт" or norm == "recipe" or norm == "recipes" then
                        return true
                    end
                end
            end
            return false
        end

        function AP:IsRecipeKnownCached(eid, link)
            local info = ScanRecipeTooltip(eid, link)
            return info and info.known == true or false
        end

        function AP:BuildAuctionRecipeCandidate(eid, buyout, count, own, nameHint, qualityHint, extra)
            eid = AP.ExtractItemId(eid)
            if not eid then return nil end
            buyout = tonumber(buyout) or 0
            count = tonumber(count) or 1
            extra = type(extra) == "table" and extra or nil
            local link = (extra and extra.link) or ("item:" .. eid)

            local gn, gl, gq, gil, giReq, gType, gSubType
            if type(GetItemInfo) == "function" then
                gn, gl, gq, gil, giReq, gType, gSubType = GetItemInfo(link)
                if not gn then gn, gl, gq, gil, giReq, gType, gSubType = GetItemInfo(eid) end
            end

            -- If recipe item metadata isn't cached yet, keep placeholder with uncachedMeta=true (NEVER auto-buy until tooltip confirms unlearned!)
            if not gn then
                local owned0, ownedWhere0 = AP:GetItemOwnedWhere(eid, 0, extra and extra.ownedIndex)
                return {
                    itemId = eid,
                    name = (nameHint and nameHint ~= "") and nameHint or ("Рецепт #" .. eid),
                    quality = tonumber(qualityHint) or 1,
                    ilvl = (extra and tonumber(extra.ilvl)) or 0,
                    link = link,
                    randProp = 0,
                    sfx = 0,
                    buyout = buyout,
                    minBid = (extra and extra.minBid) or 0,
                    count = count,
                    own = own and true or false,
                    commodity = (extra and extra.commodity) and true or false,
                    primeRow = extra and extra.primeRow or nil,
                    primeLot = extra and extra.primeLot or nil,
                    auctionIndex = extra and extra.auctionIndex or nil,
                    isRecipe = true,
                    isNew = true,
                    isCompleted = false,
                    lotTier = 0,
                    lotTierName = "Рецепт (кэш)",
                    needsForgeCheck = false,
                    gainNowPct = 0,
                    gainNowStats = 0,
                    goldPerStat = nil,
                    coreStatsSum = 0,
                    isBlacklisted = AP:IsItemBlacklisted(eid, nil),
                    isOwned = owned0,
                    ownedWhere = ownedWhere0,
                    dedupKey = "recipe:" .. tostring(eid),
                    uncachedMeta = true,
                }
            end

            local tipInfo = ScanRecipeTooltip(eid, gl or link)
            if not tipInfo then return nil end
            if tipInfo.known or tipInfo.bop or tipInfo.redOtherReq or tipInfo.redSkillReq or tipInfo.redLevelReq then return nil end
            if not tipInfo.teaches and not tipInfo.reqProfSub then return nil end

            local profSub = tipInfo.reqProfSub
            if not profSub and type(gSubType) == "string" and gSubType ~= "" then
                local subNorm = AP.Norm and AP.Norm(gSubType) or gSubType:lower()
                profSub = PROF_NAME_TO_SUB[subNorm]
            end
            local profs = AP:GetPlayerProfessions()
            local myProf = profSub and profs.bySub[profSub] or nil
            if not myProf then return nil end

            local reqSkill = tonumber(tipInfo.reqSkill) or 0
            local skillLow = reqSkill > 0 and reqSkill > (myProf.rank or 0)
            local myLvl = (type(UnitLevel) == "function") and (tonumber((UnitLevel("player"))) or 80) or 80
            local reqLvl = math.max(tonumber(tipInfo.reqCharLevel) or 0, tonumber(giReq) or 0)
            local levelLow = reqLvl > 0 and reqLvl > myLvl
            if skillLow or levelLow then return nil end
            local owned, ownedWhere = AP:GetItemOwnedWhere(eid, 0, extra and extra.ownedIndex)
            local tierLbl = myProf.short .. (reqSkill > 0 and (" " .. reqSkill) or "")
            return {
                itemId = eid,
                name = gn or nameHint or ("Рецепт #" .. eid),
                quality = (gq and gq > 0) and gq or (tonumber(qualityHint) or 1),
                ilvl = tonumber(gil) or 0,
                link = gl or link,
                randProp = 0,
                sfx = 0,
                buyout = buyout,
                minBid = (extra and extra.minBid) or 0,
                count = count,
                own = own and true or false,
                commodity = (extra and extra.commodity) and true or false,
                primeRow = extra and extra.primeRow or nil,
                primeLot = extra and extra.primeLot or nil,
                auctionIndex = extra and extra.auctionIndex or nil,
                isRecipe = true,
                isNew = true,
                isCompleted = false,
                lotTier = 0,
                lotTierName = tierLbl,
                needsForgeCheck = false,
                gainNowPct = 0,
                gainNowStats = 0,
                goldPerStat = nil,
                coreStatsSum = 0,
                recipeProfSub = profSub,
                recipeProfName = myProf.name,
                recipeProfShort = myProf.short,
                recipeReqSkill = reqSkill,
                recipeMySkill = myProf.rank or 0,
                recipeSkillLow = skillLow,
                isBlacklisted = AP:IsItemBlacklisted(eid, nil),
                isOwned = owned,
                ownedWhere = ownedWhere,
                dedupKey = "recipe:" .. tostring(eid),
                uncachedMeta = false,
            }
        end
    end

    function AP:BuildAuctionCandidate(eid, randProp, buyout, count, own, nameHint, qualityHint, extra)
        eid = AP.ExtractItemId(eid)
        if not eid then return nil end
        randProp = tonumber(randProp) or 0
        buyout = tonumber(buyout) or 0
        count = tonumber(count) or 1
        extra = type(extra) == "table" and extra or nil
        if (AP:GetSetting("aucBuyRecipes") == true or (extra and extra.allowRecipes)) and AP:IsRecipeItem(eid, extra and extra.link, extra) then
            return AP:BuildAuctionRecipeCandidate(eid, buyout, count, own, nameHint, qualityHint, extra)
        end
        local rec0 = AP.ParseItemRecord(eid)
        local ilvlHint = (extra and tonumber(extra.ilvl)) or (extra and extra.primeRow and tonumber(extra.primeRow.ilvl)) or (rec0 and rec0.ilvl) or 0
        local qHintNum = tonumber(qualityHint)
        if qHintNum == nil and extra and extra.primeRow and extra.primeRow.quality ~= nil then
            qHintNum = tonumber(extra.primeRow.quality)
        end
        if qHintNum == nil and rec0 and rec0.quality and rec0.quality > 0 then
            qHintNum = rec0.quality
        end
        local metaHint = { ilvl = ilvlHint, quality = qHintNum, eqLoc = extra and extra.eqLoc }
        local uidPart = (extra and tonumber(extra.suffix)) or 0
        if (not (extra and extra.link)) and randProp < 0 and uidPart == 0 then
            local giQ, giIlvl, giEq
            if type(GetItemInfo) == "function" then
                local _, _, q, il, _, _, _, _, eq = GetItemInfo(eid)
                giQ, giIlvl, giEq = q, il, eq
            end
            uidPart = AP.EstimateRandomSuffixFactor(
                (giIlvl and giIlvl > 0 and giIlvl) or ilvlHint,
                (giQ and giQ > 0 and giQ) or (qHintNum and qHintNum > 0 and qHintNum) or 2,
                (giEq and giEq ~= "" and giEq) or (rec0 and rec0.inv)
            )
            metaHint.uidEstimated = true
        end
        local link = (extra and extra.link) or ("item:" .. eid .. ":" .. ((extra and extra.ench) or 0) .. ":0:0:0:0:" .. randProp .. ":" .. uidPart)
        local usable = AP:CanHeroAbsorb(eid, link, metaHint)
        if not usable then return nil end
        local info = AP:GetItemInfo(eid, link, metaHint)
        if not info or info.isCompleted then return nil end

        local forgeKey = eid .. ":" .. buyout .. ":" .. count
        local forgeKeyOne = (count ~= 1) and (eid .. ":" .. buyout .. ":1") or nil
        local srvTier = (extra and extra.forgeMap and (extra.forgeMap[forgeKey] or (forgeKeyOne and extra.forgeMap[forgeKeyOne])))
        if srvTier == nil and AP.auctionForge then
            srvTier = AP.auctionForge[forgeKey]
            if srvTier == nil and forgeKeyOne then
                srvTier = AP.auctionForge[forgeKeyOne]
            end
        end

        info.link = link
        info.randProp = randProp
        info.uidEstimated = metaHint.uidEstimated or nil
        info.uncachedMeta = (not (rec0 and rec0.statsKnown)) and (type(GetItemInfo) == "function") and (GetItemInfo(eid) == nil) and (GetItemInfo(link) == nil)
        if randProp ~= 0 then
            info.hasRandomSuffix = true
            -- Prefer full suffixed name from AH server / client cache over bare base template name
            if nameHint and nameHint ~= "" and ((not info.name) or info.name == "" or info.name:find("^Предмет #") or (rec0 and info.name == rec0.name and #nameHint > #info.name)) then
                info.name = nameHint
            end
        elseif (not info.name or info.name == "" or info.name:find("^Предмет #")) and nameHint and nameHint ~= "" then
            info.name = nameHint
        end
        if (not info.quality or info.quality <= 0) and qHintNum and qHintNum > 0 then
            info.quality = qHintNum
        end
        if (not info.ilvl or info.ilvl <= 0) and ilvlHint > 0 then
            info.ilvl = ilvlHint
        end
        info.buyout = buyout
        info.minBid = (extra and extra.minBid) or 0
        info.count = count
        info.own = own and true or false
        info.commodity = (extra and extra.commodity) and true or false
        info.primeRow = extra and extra.primeRow or nil
        info.primeLot = extra and extra.primeLot or nil
        info.auctionIndex = extra and extra.auctionIndex or nil
        info.isBlacklisted = AP:IsItemBlacklisted(eid, srvTier)
        local owned, ownedWhere = AP:GetItemOwnedWhere(eid, randProp, extra and extra.ownedIndex)
        info.isOwned = owned
        info.ownedWhere = ownedWhere
        info.dedupKey = (randProp ~= 0) and (eid .. ":" .. randProp) or tostring(eid)

        if srvTier ~= nil and srvTier > info.doneTier then
            local lotPct = AP.TIER_PCT[srvTier] or 20
            info.lotTier = srvTier
            info.lotTierName = AP.TIER_NAMES[srvTier] or AP.TIER_NAMES[0]
            info.needsForgeCheck = false
            info.gainNowPct = math.max(0, lotPct - (info.curPct or 0))
            info.gainNowStats = math.floor((info.coreStatsSum or 0) * (info.gainNowPct / 100) + 0.5)
        elseif srvTier ~= nil and AP:GetSetting("aucBuyToTitan") ~= true then
            -- Server explicitly confirmed lot tier is <= player's absorbed tier: no upgrade
            return nil
        else
            info.lotTier = info.isNew and 0 or srvTier
            info.lotTierName = info.isNew and (AP.TIER_NAMES[0] or "Обычный") or ("Ковка (" .. (info.doneTierName or "") .. ")")
            info.needsForgeCheck = not info.isNew
            info.gainNowPct = info.isNew and (info.newBasePct or AP.TIER_PCT[0] or 20) or 0
            info.gainNowStats = info.isNew and (info.immediateNewStats or 0) or 0
        end

        if buyout > 0 and (info.gainNowStats or 0) > 0 then
            info.goldPerStat = (buyout / 10000) / info.gainNowStats
        else
            info.goldPerStat = nil
        end
        return info
    end

    function AP:EvaluateAuctionAutoBuy(it, opts)
        opts = type(opts) == "table" and opts or {}
        if not it or not it.itemId then return false, "invalid", "Некорректный лот" end
        if it.isCompleted then return false, "done", "Уже поглощено (90%)" end
        if it.own then return false, "own", "Собственный лот" end
        if it.commodity then return false, "commodity", "Расходник (не экипировка)" end
        if it.isBlacklisted then return false, "blacklist", "В черном списке" end
        if it.uncachedMeta then return false, "uncached", "Кэш предмета загружается..." end
        local dkey = it.dedupKey or tostring(it.itemId)
        local lotId = it.primeLot and it.primeLot.id
        if lotId and opts.boughtLotIds and opts.boughtLotIds[lotId] then
            return false, "bought", "Лот уже куплен в этой сессии"
        elseif (not lotId) and opts.sessionBought and opts.sessionBought[dkey] then
            return false, "bought", "Уже куплено в этой сессии"
        end
        if opts.sessionSkipped and opts.sessionSkipped[dkey] then
            return false, "skipped", "Пропущено в этой сессии"
        end
        if opts.skipOwned ~= false and it.ownedWhere then
            return false, "owned", "Уже есть (" .. tostring(it.ownedWhere) .. ")"
        end
        local isTitanDupMode = (not it.isRecipe) and (not it.isNew) and (not it.isCompleted) and ((it.doneTier or -1) < 3)
            and (opts.buyToTitan == true or opts.allowDuplicateForge == true)
        if it.isRecipe then
            if opts.buyRecipes == false then return false, "filter_recipe", "Выкуп рецептов отключен" end
            if it.recipeSkillLow then
                return false, "skill_low", string.format("Не хватает навыка (%d/%d)", it.recipeMySkill or 0, it.recipeReqSkill or 0)
            end
            if it.recipeLevelLow then
                return false, "level_low", string.format("Не хватает уровня (%d)", it.recipeReqLevel or 0)
            end
            local tipCheck = (type(AP.InspectRecipeTooltip) == "function") and AP:InspectRecipeTooltip(it.itemId, it.link) or nil
            if tipCheck then
                if tipCheck.known then return false, "known_recipe", "Рецепт уже изучен" end
                if tipCheck.redSkillReq or tipCheck.redOtherReq then
                    return false, "skill_low", "Нельзя изучить (не хватает навыка/требований)"
                end
                if tipCheck.redLevelReq then
                    return false, "level_low", "Не хватает уровня для изучения"
                end
            elseif type(AP.IsRecipeKnownCached) == "function" and AP:IsRecipeKnownCached(it.itemId, it.link) then
                return false, "known_recipe", "Рецепт уже изучен"
            end
            if it.recipeProfSub and (it.recipeReqSkill or 0) > 0 and type(AP.GetPlayerProfessions) == "function" then
                local profs = AP:GetPlayerProfessions()
                local mp = profs and profs.bySub and profs.bySub[it.recipeProfSub]
                if not mp or (mp.rank or 0) < (it.recipeReqSkill or 0) then
                    return false, "skill_low", string.format("Не хватает навыка (%d/%d)", (mp and mp.rank) or 0, it.recipeReqSkill or 0)
                end
            end
            local reqCharLvl = tonumber(it.recipeReqLevel) or (tipCheck and tonumber(tipCheck.reqCharLevel)) or 0
            if reqCharLvl > 0 and type(UnitLevel) == "function" then
                local myLvl = tonumber((UnitLevel("player"))) or 80
                if myLvl < reqCharLvl then
                    return false, "level_low", string.format("Не хватает уровня (%d/%d)", myLvl, reqCharLvl)
                end
            end
        elseif isTitanDupMode then
            -- Non-Full-Titan item bought as a copy to forge up to Titan (90%) at Valdris
            local rem = tonumber(it.remainStats) or 0
            if rem <= 0 and (tonumber(it.gainNowStats) or 0) <= 0 and (tonumber(it.curPct) or 0) >= 90 then
                return false, "done", "Уже поглощено (90%)"
            end
        else
            if it.needsForgeCheck or it.lotTier == nil then
                return false, "unverified_forge", "Тир ковки не подтвержден сервером"
            end
            if it.isNew then
                if opts.buyNew == false then return false, "filter_new", "Выкуп новых отключен" end
            else
                if opts.buyForge == false then return false, "filter_forge", "Выкуп ковки отключен" end
                if (it.lotTier or -1) <= (it.doneTier or -1) then
                    return false, "no_upgrade", "Не повышает тир ковки"
                end
            end
            local gainCheck = tonumber(it.gainNowStats) or 0
            if gainCheck <= 0 and (tonumber(it.gainNowPct) or 0) <= 0 then
                return false, "no_gain", "Нет прироста поглощения"
            end
        end
        local gain = tonumber(it.gainNowStats) or 0
        if isTitanDupMode and gain <= 0 then
            gain = tonumber(it.remainStats) or 0
        end
        local bo = tonumber(it.buyout) or 0
        if bo <= 0 then
            return false, "no_buyout", "Нет цены выкупа (только ставка)"
        end
        local maxP = tonumber(opts.maxPriceCopper) or 0
        if maxP > 0 and bo > maxP then
            return false, "over_max_price", string.format("Дороже лимита (%d зол.)", math.floor(maxP / 10000))
        end
        local maxGps = tonumber(opts.maxPerStatCopper) or 0
        if (not it.isRecipe) and maxGps > 0 then
            if gain <= 0 then
                return false, "zero_stats", "0 базовых стат (активен лимит з./стат)"
            end
            if bo > maxGps * gain then
                return false, "over_gps", string.format("Дороже %.1f зол./стат", maxGps / 10000)
            end
        end
        local money = opts.money
        if money == nil then
            money = (type(GetMoney) == "function" and GetMoney()) or 0
        end
        if bo > money then
            return false, "no_money", "Недостаточно золота"
        end
        local resv = tonumber(opts.reserveCopper) or 0
        if resv > 0 and (money - bo) < resv then
            return false, "reserve", string.format("Ниже резерва (%d зол.)", math.floor(resv / 10000))
        end
        return true, "ok", "Подходит под автовыкуп"
    end

    function AP:SortAuctionCandidates(out, sortMode)
        sortMode = sortMode or AP:GetSetting("aucSortBy") or "gps"
        local eng = AP.aucEngine
        local boughtMap = eng and eng.sessionBought or nil
        local skippedMap = eng and eng.sessionSkipped or nil
        local function GetPriorityBucket(it)
            local dkey = it.dedupKey or tostring(it.itemId)
            if boughtMap and boughtMap[dkey] then return 0 end -- [Купл.] -> самый конец списка
            if it.isOwned or it.ownedWhere then return 1 end -- [Есть] -> конец списка
            if (skippedMap and skippedMap[dkey]) or it.own or it.isBlacklisted or it.commodity then return 2 end -- [Проп.] / [Свой] / [ЧС]
            if it.uncachedMeta or (it.buyout or 0) <= 0 then return 3 end -- кэш / только ставка
            if it.needsForgeCheck and AP:GetSetting("aucBuyToTitan") ~= true then return 3 end -- [Пров.]
            return 4 -- Нет у игрока и готово к выкупу -> верх списка
        end
        table.sort(out, function(a, b)
            local ab = GetPriorityBucket(a)
            local bb = GetPriorityBucket(b)
            if ab ~= bb then return ab > bb end
            if sortMode == "gps" then
                local ag = a.goldPerStat and math.floor(a.goldPerStat * 10000 + 0.5) or 1e16
                local bg = b.goldPerStat and math.floor(b.goldPerStat * 10000 + 0.5) or 1e16
                if ag ~= bg then return ag < bg end
                if (a.gainNowStats or 0) ~= (b.gainNowStats or 0) then return (a.gainNowStats or 0) > (b.gainNowStats or 0) end
                if (a.buyout or 0) ~= (b.buyout or 0) then return (a.buyout or 0) < (b.buyout or 0) end
            elseif sortMode == "price" then
                local ap = (a.buyout and a.buyout > 0) and a.buyout or 1e15
                local bp = (b.buyout and b.buyout > 0) and b.buyout or 1e15
                if ap ~= bp then return ap < bp end
                if (a.gainNowStats or 0) ~= (b.gainNowStats or 0) then return (a.gainNowStats or 0) > (b.gainNowStats or 0) end
            else
                -- "stats" (default)
                if (a.gainNowStats or 0) ~= (b.gainNowStats or 0) then return (a.gainNowStats or 0) > (b.gainNowStats or 0) end
                if (a.isNew and 1 or 0) ~= (b.isNew and 1 or 0) then return a.isNew end
                if (a.remainStats or 0) ~= (b.remainStats or 0) then return (a.remainStats or 0) > (b.remainStats or 0) end
                if (a.buyout or 0) ~= (b.buyout or 0) then return (a.buyout or 0) < (b.buyout or 0) end
            end
            if (a.itemId or 0) ~= (b.itemId or 0) then return (a.itemId or 0) < (b.itemId or 0) end
            return (a.randProp or 0) < (b.randProp or 0)
        end)
        return out
    end

    function AP:GetAuctionForgeCandidates()
        local out = {}
        local ownedIdx = AP:BuildOwnedItemsIndex()
        local pah = rawget(_G, "PrimeAH")
        if pah and pah.frame and pah.frame:IsShown() then
            local panels = pah.panels or {}
            local ib = panels.itemBuy
            if ib and ib:IsShown() and ib.entry and ib.ItemList and type(ib.ItemList.data) == "table" then
                local eid = ib.entry
                for idx, d in ipairs(ib.ItemList.data) do
                    if idx > 250 then break end
                    local c = AP:BuildAuctionCandidate(eid, d.randProp or 0, d.buyout or 0, d.count or 1, d.own, ib.row and ib.row.name, ib.row and ib.row.quality, {
                        ench = d.ench or 0,
                        suffix = d.suffix or 0,
                        minBid = d.minBid or 0,
                        primeRow = ib.row,
                        primeLot = d,
                        ownedIndex = ownedIdx,
                    })
                    if c then table.insert(out, c) end
                end
            elseif panels.browse and panels.browse:IsShown() and pah.browse and pah.browse.list and type(pah.browse.list.data) == "table" then
                for idx, d in ipairs(pah.browse.list.data) do
                    if idx > 250 then break end
                    if d.entry then
                        local c = AP:BuildAuctionCandidate(d.entry, d.randProp or 0, d.minBuy or 0, d.qty or 1, d.own, d.name, d.quality, {
                            commodity = d.commodity and true or false,
                            primeRow = d,
                            ownedIndex = ownedIdx,
                        })
                        if c then table.insert(out, c) end
                    end
                end
            end
            return AP:SortAuctionCandidates(out)
        end

        if not _G.AuctionFrameBrowse or not _G.AuctionFrameBrowse:IsShown() or type(GetAuctionItemInfo) ~= "function" then
            return out
        end
        local batchN = (type(GetNumAuctionItems) == "function" and tonumber((GetNumAuctionItems("list")))) or 0
        local off = (type(FauxScrollFrame_GetOffset) == "function" and _G.BrowseScrollFrame and FauxScrollFrame_GetOffset(_G.BrowseScrollFrame)) or 0
        local startIdx = (batchN > 0) and 1 or (off + 1)
        local endIdx = (batchN > 0) and math.min(50, batchN) or (off + (_G.NUM_BROWSE_TO_DISPLAY or 8))
        local meName = (type(UnitName) == "function") and UnitName("player") or nil
        for idx = startIdx, endIdx do
            local nm, _, count, quality, _, _, minBid, _, buyout9, buyout10, _, owner12, _, owner14, _, _, itemId17 = GetAuctionItemInfo("list", idx)
            local link = (type(GetAuctionItemLink) == "function") and GetAuctionItemLink("list", idx) or nil
            local itemId = itemId17 or (link and AP.ExtractItemId(link))
            local buyout = (itemId17 and buyout10) or buyout9 or 0
            local owner = (itemId17 and owner14) or owner12
            local isOwn = (meName and owner and owner == meName) and true or false
            if nm and itemId then
                local randProp = link and AP.ExtractSuffix(link) or 0
                local c = AP:BuildAuctionCandidate(itemId, randProp, buyout, count or 1, isOwn, nm, quality, {
                    link = link or ("item:" .. itemId),
                    minBid = minBid or 0,
                    auctionIndex = idx,
                    ownedIndex = ownedIdx,
                })
                if c then table.insert(out, c) end
            end
        end
        return AP:SortAuctionCandidates(out)
    end

    local giftCache = { data = nil, key = nil, tipDescBySpell = {} }

    local function ComputeDayRemaining()
        local h, m = 0, 0
        if type(GetGameTime) == "function" then
            h, m = GetGameTime()
        end
        local rem = 24 * 3600 - ((tonumber(h) or 0) * 3600 + (tonumber(m) or 0) * 60)
        if rem <= 0 then rem = rem + 86400 end
        return rem, string.format("%02d:%02d:00", math.floor(rem / 3600), math.floor((rem % 3600) / 60))
    end

    local function ReadBuffDescriptionOnce(auraIndex, cacheKey)
        if giftCache.tipDescBySpell[cacheKey] ~= nil then
            return giftCache.tipDescBySpell[cacheKey]
        end
        if AP.IsInCombat() then return nil end
        local tip = _G.AttuneParserScanTip
        if not tip or type(tip.SetUnitBuff) ~= "function" then return nil end
        tip:SetOwner(UIParent, "ANCHOR_NONE")
        tip:ClearLines()
        local ok = pcall(function() tip:SetUnitBuff("player", auraIndex) end)
        local parts = {}
        if ok then
            for lineIdx = 2, (tip:NumLines() or 0) do
                local fs = _G["AttuneParserScanTipTextLeft" .. lineIdx]
                local t = fs and fs:GetText()
                if t and t ~= "" and not t:find("Дар исчезнет через:", 1, true) and not t:find("Осталось", 1, true) then
                    table.insert(parts, t)
                end
            end
        end
        tip:Hide()
        local joined = (#parts > 0) and table.concat(parts, " ") or ""
        if ok and joined ~= "" then
            giftCache.tipDescBySpell[cacheKey] = joined
        end
        return joined
    end

    function AP:GetActiveDailyGift(forceRefresh)
        local remSec, remStr = ComputeDayRemaining()
        local gKey, gName, gIcon, gSpell, gIdx = nil, nil, nil, nil, nil
        local hasElixir = false
        local hasExpElixir = false
        local hasExpHoliday = false
        local hasNewbieBless = false
        local professionPct = 0
        local hasAuraFn = (type(UnitAura) == "function")
        if hasAuraFn then
            for i = 1, 40 do
                local nm, _, ic, _, _, _, _, _, _, _, sid = UnitAura("player", i, "HELPFUL")
                if not nm then break end
                if AP.isHardmode and sid and sid >= 413020 and sid <= 413025 then
                    professionPct = math.max(professionPct, sid - 413019)
                end
                local dk = AP.DAILY_GIFT_NAMES[nm]
                -- A same-name aura from another realm is not the Hardmode Saturday gift.
                if AP.isHardmode and dk == "sat" and sid and sid > 0 and sid ~= 900206 then dk = nil end
                if not dk then
                    if sid == 900204 then
                        dk = "thu"
                    elseif sid == 900206 or (not AP.isHardmode and sid == 900214) then
                        dk = "sat"
                    elseif sid == 900207 then
                        dk = "sun"
                    end
                end
                if dk then
                    gKey, gName, gIcon, gSpell, gIdx = dk, nm, ic, sid, i
                elseif sid == 900210 or nm:find("Эликсир поглощения", 1, true) then
                    hasElixir = true
                elseif sid == 900211 or nm:find("Эликсир двойного опыта", 1, true) then
                    hasExpElixir = true
                elseif sid == 900125 or nm:find("Праздник опыта", 1, true) then
                    hasExpHoliday = true
                elseif sid == 1040174 or sid == 1040079 or nm:find("Благословение новичка", 1, true) then
                    hasNewbieBless = true
                end
            end
        end

        local desc = ""
        local parsedNum, parsedUnit = nil, nil
        if gIdx then
            local cKey = tostring(gSpell or gName)
            desc = ReadBuffDescriptionOnce(gIdx, cKey) or ""
            if desc ~= "" then
                local pct = desc:match("(%d+)%%")
                if pct then
                    parsedNum, parsedUnit = tonumber(pct), "%"
                else
                    local mult = desc:match("[xX](%d+[%.%,]?%d*)") or desc:match("х(%d+[%.%,]?%d*)") or desc:match("Х(%d+[%.%,]?%d*)")
                    if mult then
                        mult = mult:gsub(",", ".")
                        parsedNum, parsedUnit = tonumber(mult), "x"
                    end
                end
            end
        end

        local mw = AP.mentorWhere
        local isWed = (gKey == "wed")
        local isThu = (gKey == "thu" or gSpell == 900204)
        local isSat = gKey == "sat"
        local isSun = (gKey == "sun" or gSpell == 900207)
        if not hasAuraFn and mw and mw.v2 then
            if (mw.gift or 0) > 0 then isSat = true end
            if (mw.elixir or 0) > 0 then hasElixir = true end
        end
        local xpMult = 1 + (isSat and 1 or 0) + (hasElixir and 1 or 0)

        local res = {
            active = (gKey ~= nil),
            key = gKey,
            name = gName,
            spellId = gSpell,
            icon = gIcon,
            desc = desc,
            parsedNum = parsedNum,
            parsedUnit = parsedUnit,
            isWednesday = isWed,
            isThursday = isThu,
            isSaturday = isSat,
            isSunday = isSun,
            hasElixir = hasElixir,
            hasExpElixir = hasExpElixir,
            hasExpHoliday = hasExpHoliday,
            hasNewbieBless = hasNewbieBless,
            professionPct = professionPct,
            xpMult = xpMult,
            vendorRefundPct = isThu and 100 or 50,
            remSeconds = remSec,
            remText = remStr,
        }
        AP.activeGift = res
        return res
    end

    function AP:GetForgeMaterialStock()
        local ids = AP.FORGE_ITEM_IDS
        local cnt = function(id)
            if type(GetItemCount) ~= "function" then return 0 end
            return tonumber(GetItemCount(id, true)) or 0
        end
        local bg = AP.bagum or {}
        local r1 = (bg.r1 and bg.r1 > 0) and bg.r1 or 3
        local r2 = (bg.r2 and bg.r2 > 0) and bg.r2 or 3
        local fee = (bg.fee and bg.fee >= 0) and bg.fee or 1000000
        local boxes = 0
        for _, bid in ipairs(ids.titanBoxes) do
            boxes = boxes + cnt(bid)
        end
        local dEp = cnt(ids.dustEpic)
        local dLg = cnt(ids.dustLeg)
        local dTi = cnt(ids.dustTit)
        local epToLg = math.floor(dEp / r1)
        local lgAfterCraft = dLg + epToLg
        local lgToTi = math.floor(lgAfterCraft / r2)
        local frost = cnt(ids.frostEmblem)
        local triumph = cnt(ids.triumphEmblem)
        local masteryTok = cnt(ids.masteryToken or 70000)
        local triToFrost = math.floor(triumph / 2)
        local frostFromEmblems = triToFrost
            + math.floor(cnt(45624) / 3)
            + math.floor(cnt(40753) / 3)
            + math.floor(cnt(40752) / 3)
        return {
            dustEpic = dEp,
            dustLeg = dLg,
            dustTit = dTi,
            titanBoxes = boxes,
            totalTitanInstant = dTi + boxes,
            epicToLeg = epToLg,
            epicRem = dEp % r1,
            legAfterCraft = lgAfterCraft,
            legToTit = lgToTi,
            legDirectToTit = math.floor(dLg / r2),
            legRem = lgAfterCraft % r2,
            craftableTit = lgToTi,
            totalTitPotential = dTi + boxes + lgToTi,
            rate1 = r1,
            rate2 = r2,
            bagumFeeCopper = fee,
            bagumTitCostCopper = (epToLg + lgToTi) * fee,
            bagumOpen = (bg.open == true),
            bagumDustEnabled = (bg.dustEn == true),
            frostEmblem = frost,
            triumphEmblem = triumph,
            masteryToken = masteryTok,
            triToFrost = triToFrost,
            frostFromLowerEmblems = frostFromEmblems,
            totalFrostPotential = frost + frostFromEmblems,
        }
    end

    function AP.EstimateItemRequiredXp(ilvl)
        ilvl = tonumber(ilvl) or 0
        if ilvl <= 0 then return 0 end
        return math.max(1, math.floor(0.24 * ilvl * ilvl + 0.5))
    end

    local GUILD_ATTUNE_PERKS = { [900063] = 5, [900061] = 10, [900064] = 25 }
    local GUILD_EXP_PERKS = { [900065] = 5, [900066] = 10, [900067] = 15, [900068] = 25 }

    local function ScanGuildPerkBonuses()
        local gLvl = type(GetGuildXP) == "function" and tonumber((GetGuildXP()))
        local nPerks = type(GetGuildNumPerks) == "function" and tonumber((GetGuildNumPerks()))
        if not gLvl or not nPerks or nPerks <= 0 or type(GetGuildPerks) ~= "function" then
            -- The mentor reports absorption only, never the character levelling perk.
            return AP.guildAttuneBonusPct or 0, giftCache.guildExpPct or 0, false
        end
        local cacheKey = gLvl .. ":" .. nPerks
        if giftCache.guildBonusKey == cacheKey and giftCache.guildBonusPct ~= nil then
            return giftCache.guildBonusPct, giftCache.guildExpPct or 0, true
        end
        local bestAttune, bestExp = 0, 0
        local needTip = false
        for i = 1, nPerks do
            local sid, reqLvl = GetGuildPerks(i)
            if sid and (not reqLvl or gLvl >= reqLvl) then
                if GUILD_ATTUNE_PERKS[sid] then
                    if GUILD_ATTUNE_PERKS[sid] > bestAttune then bestAttune = GUILD_ATTUNE_PERKS[sid] end
                elseif GUILD_EXP_PERKS[sid] then
                    if GUILD_EXP_PERKS[sid] > bestExp then bestExp = GUILD_EXP_PERKS[sid] end
                else
                    needTip = true
                end
            end
        end
        if needTip and not AP.IsInCombat() and _G.AttuneParserScanTip then
            local tip = _G.AttuneParserScanTip
            for i = 1, nPerks do
                local sid, reqLvl = GetGuildPerks(i)
                if sid and (not reqLvl or gLvl >= reqLvl) and not GUILD_ATTUNE_PERKS[sid] and not GUILD_EXP_PERKS[sid] then
                    local spLink = (type(GetSpellLink) == "function" and GetSpellLink(sid)) or ("spell:" .. sid)
                    tip:SetOwner(UIParent, "ANCHOR_NONE")
                    tip:ClearLines()
                    local ok = pcall(tip.SetHyperlink, tip, spLink)
                    if ok then
                        for li = 1, (tip:NumLines() or 0) do
                            local fs = _G["AttuneParserScanTipTextLeft" .. li]
                            local txt = fs and fs:GetText()
                            if txt then
                                local lowT = AP.Norm and AP.Norm(txt) or txt:lower()
                                if lowT:find("поглощ", 1, true) then
                                    local pct = tonumber(txt:match("(%d+)%%"))
                                    if pct and pct > bestAttune then bestAttune = pct end
                                elseif lowT:find("опытност", 1, true) or (lowT:find("опыт", 1, true) and not lowT:find("гильди", 1, true)) then
                                    local pct = tonumber(txt:match("(%d+)%%"))
                                    if pct and pct > bestExp then bestExp = pct end
                                end
                            end
                        end
                    end
                    tip:Hide()
                end
            end
        elseif needTip and AP.IsInCombat() then
            return math.max(AP.guildAttuneBonusPct or 0, bestAttune), math.max(giftCache.guildExpPct or 0, bestExp), false
        end
        giftCache.guildBonusKey = cacheKey
        giftCache.guildBonusPct = bestAttune
        giftCache.guildExpPct = bestExp
        local mwGuild = (AP.mentorWhere and AP.mentorWhere.v2 and tonumber(AP.mentorWhere.guildPct)) or 0
        if bestAttune > 0 or mwGuild <= 0 then
            AP.guildAttuneBonusPct = bestAttune
        else
            AP.guildAttuneBonusPct = mwGuild
        end
        return bestAttune, bestExp, true
    end

    local function ResolveGuildAttuneBonus()
        if type(IsInGuild) == "function" and not IsInGuild() then
            AP.guildAttuneBonusPct = 0
            return 0, true, 0, true
        end
        local gAtt, gExp, gKnown = ScanGuildPerkBonuses()
        local mwPct = AP.mentorWhere and AP.mentorWhere.v2 and tonumber(AP.mentorWhere.guildPct)
        if mwPct then
            local res = (mwPct > 0 and mwPct or gAtt or 0)
            AP.guildAttuneBonusPct = res
            return res, true, gExp, gKnown
        end
        return gAtt, gKnown, gExp, gKnown
    end

    -- Hardmode shows the character bonus in chat. Items and Paragon have separate rates.
    AP.XPDifficulties = {
        { name = "Необычная",    character = 30,  paragon = 0 },
        { name = "Эпическая",    character = 60,  paragon = 5 },
        { name = "Легендарная", character = 120, paragon = 15 },
        { name = "Титаническая", character = 200, paragon = 25 },
    }
    AP.XPQuests = {
        { name = "Разговор или доставка", base = 40,  field = "talkXP" },
        { name = "Обычное задание",      base = 100, field = "normalXP" },
        { name = "Групповое задание",    base = 200, field = "groupXP" },
        { name = "Подземелье или рейд",  base = 350, field = "dungeonXP" },
    }

    -- The server rounds guild and profession bonuses separately. The profession
    -- multiplier is a C++ float in [1,2), including when the award lands on .5.
    local function questAward(base, guildPct, professionPct, giftMult)
        local guild = math.floor(base * (1 + guildPct / 100) + 0.5)
        local floatStep = 2 ^ 23
        local profession = math.floor((1 + professionPct / 100) * floatStep + 0.5) / floatStep
        return math.floor(guild * profession + 0.5) * giftMult
    end

    function AP:GetAttuneXPBonuses(gift)
        gift = gift or AP:GetActiveDailyGift()
        local guildPct, guildKnown, guildExp, expKnown = ResolveGuildAttuneBonus()
        local prof = gift.professionPct or 0
        if AP.isHardmode and type(IsSpellKnown) == "function" then
            for rank = 6, prof + 1, -1 do
                if IsSpellKnown(413019 + rank) then prof = rank; break end
            end
        end
        local daily = gift.xpMult or 1
        local result = {
            gift = gift, isSaturday = gift.isSaturday, hasElixir = gift.hasElixir, hasExpElixir = gift.hasExpElixir,
            guildPct = guildPct, guildKnown = guildKnown, guildExpPct = guildExp, guildExpKnown = expKnown,
            professionPct = prof, xpMult = daily * (1 + guildPct / 100) * (1 + prof / 100),
        }
        for _, quest in ipairs(AP.XPQuests) do
            result[quest.field] = questAward(quest.base, guildPct, prof, daily)
        end
        return result
    end

    -- Pass only the running key and the instance rank. A key in the bags and
    -- the rank selected for the next run do not describe the current instance.
    function AP:GetAttuneInstanceXP(level, mapId, keyLevel, rank)
        level = tonumber(level) or 0
        local difficulty = 1 + 0.10 * math.max(0, level - 1)
        if level ~= 4 then rank = nil end
        local step = rank and rank.step or 0
        local map = AP.Data.attuneMapMult and AP.Data.attuneMapMult[mapId]
        local mult = map and map * (rank and rank.absorb or 1)
        local key = tonumber(keyLevel) or 0
        if mult and key > 0 then
            local extra = key - 1
            local bonus = 1 + 0.02 * math.min(extra, 20) + 0.04 * math.max(0, extra - 20)
            mult = math.max(mult, 1.2) * math.min(3, bonus)
        end
        return {
            difficulty = difficulty, rank = step, mobMult = mult and mult * difficulty,
            cap = math.floor(4000 * difficulty * (1 + 0.15 * step) + 0.5),
        }
    end

    local doubleNames = {
        [900125] = "Праздник опыта", [900211] = "Эликсир двойного опыта",
        [900207] = "Дар Воскресенья", [1040174] = "Благословение новичка",
    }
    function AP:GetParagonXPBreakdown(eq)
        eq = eq or AP:GetAttuneXPBonuses()
        local gift = eq.gift or AP:GetActiveDailyGift()
        local native = rawget(_G, "serverData")
        if type(native) ~= "table" then native = nil end
        local sd = native and native.dlvl ~= nil and native or AP.paragonMods or native or {}
        local x2Sources = {}
        if gift.hasExpElixir then x2Sources[#x2Sources + 1] = doubleNames[900211] end
        if gift.isSunday then x2Sources[#x2Sources + 1] = doubleNames[900207] end
        if gift.hasExpHoliday then x2Sources[#x2Sources + 1] = doubleNames[900125] end
        if gift.hasNewbieBless then x2Sources[#x2Sources + 1] = doubleNames[1040174] end
        local sdX2 = (tonumber(sd.x2) or 0) > 0
        if #x2Sources == 0 and sdX2 then
            x2Sources[1] = doubleNames[tonumber(sd.x2src)] or "Удвоение опыта"
        end
        local hasX2 = (#x2Sources > 0) or sdX2
        local x2Mult = hasX2 and 2 or 1
        local perkPts = tonumber(sd.stat19) or (type(sd.stats) == "table" and tonumber(sd.stats[19]) or nil)
        if perkPts then perkPts = math.max(0, perkPts - (tonumber(sd.stat19Pending) or 0)) end
        local perkPct = (perkPts or 0) * 0.5
        local dlvl = math.max(0, tonumber(sd.dlvl) or 0)
        local difficultyKnown = (tonumber(sd.dlvl) or -1) >= 0 and (dlvl == 0 or (tonumber(sd.dlvlBonus) or -1) >= 0)
        local dlvlBonus = dlvl > 0 and math.max(0, tonumber(sd.dlvlBonus) or 0) or 0
        local mapXP = tonumber(sd.mapXP) or 100
        if mapXP < 0 then mapXP = 100 end
        local rank = AP.isHardmode and dlvl == 4 and AP.instanceRank or nil
        if rank and difficultyKnown then dlvlBonus = dlvlBonus + rank.paragon end
        local level = tonumber(sd.level) or (native and tonumber(native.level))
            or (AP.paragon and AP.paragon.isParagonHT and tonumber(AP.paragon.level)) or nil
        local difficulty = AP.XPDifficulties[dlvl]
        local vow = 0
        if AP.isHardmode and level and level >= 500 then vow = level >= 1000 and 20 or 10 end
        local mobMultBase = x2Mult * (1 + perkPct / 100) * (1 + dlvlBonus / 100) * (mapXP / 100) * (1 + vow / 100)
        return {
            attuneMult = eq.xpMult or 1,
            attuneIsSaturday = eq.isSaturday == true,
            attuneHasElixir = eq.hasElixir == true,
            attuneGuildPct = eq.guildPct or 0,
            attuneGuildKnown = eq.guildKnown ~= false,
            paragonX2Active = hasX2,
            paragonX2Mult = x2Mult,
            paragonX2Source = x2Sources[1],
            paragonX2Sources = x2Sources,
            paragonX2Wasted = (#x2Sources > 1),
            paragonDifficultyKnown = difficultyKnown,
            paragonDataKnown = difficultyKnown and perkPts ~= nil and level ~= nil and (tonumber(sd.mapXP) or -1) >= 0,
            paragonPerkPts = perkPts,
            paragonPerkPct = perkPct,
            paragonDlvl = dlvl,
            paragonDlvlName = difficulty and difficulty.name,
            paragonDlvlBonus = dlvlBonus,
            paragonDlvlChatBonus = difficulty and difficulty.character or 0,
            paragonMapXP = mapXP,
            paragonMobMult = mobMultBase,
            paragonVowPct = vow,
            instanceRank = rank,
            guildExpPct = eq.guildExpPct or 0,
            guildExpKnown = eq.guildExpKnown,
            hasExpElixir = gift.hasExpElixir == true,
        }
    end
    -- custom_paragon.cpp ApplyXPMods truncates each stage separately.
    -- Keep this example scoped to a 100 XP kill, never a prediction for an unknown target.
    function AP.GetParagonMobExample(px)
        if not AP.isHardmode or not px.paragonDataKnown or px.paragonMapXP == 0 then return end
        if px.paragonDlvl == 4 and not px.instanceRank then return end
        local doubled = 100 * px.paragonX2Mult
        local difficulty = math.floor(doubled * (100 + px.paragonDlvlBonus) / 100)
        local perk = difficulty + math.floor(difficulty * px.paragonPerkPct / 100)
        local zone = math.floor(perk * px.paragonMapXP / 100)
        local total = math.floor(zone * (100 + px.paragonVowPct) / 100)
        return { doubled, difficulty, perk, zone, total }
    end

    -- The summary, help window and chat must explain the same multipliers.
    -- The guild perk for levelling the character is separate from Paragon.
    function AP.FormatXPBonuses(eq, px)
        local items, paragon = {}, {}
        local function addPct(list, label, value)
            if value and value > 0 then list[#list + 1] = label .. " +" .. AP.FormatMult(value):gsub("%.", ",") .. "%" end
        end
        if eq.guildKnown then addPct(items, "Гильдия", eq.guildPct) end
        addPct(items, "Чутьё эссенций", eq.professionPct)
        if eq.isSaturday then items[#items + 1] = "Дар Субботы +100%" end
        if eq.hasElixir then items[#items + 1] = "Эликсир поглощения +100%" end
        if eq.guildKnown == false then items[#items + 1] = "бонус гильдии пока неизвестен" end
        if px.paragonX2Active then
            paragon[#paragon + 1] = (px.paragonX2Source or "Удвоение опыта") .. " x2"
        end
        addPct(paragon, "Перк «Опыт Парагона»", px.paragonPerkPct)
        addPct(paragon, px.paragonVowPct == 20 and "вехи 500 и 1000" or "веха 500", px.paragonVowPct)
        local difficulty = px.paragonDlvlName or "сложность"
        if px.instanceRank then difficulty = "Титан " .. px.instanceRank.step end
        if px.paragonDifficultyKnown then addPct(paragon, difficulty, px.paragonDlvlBonus) end
        if px.paragonMapXP and px.paragonMapXP ~= 100 then
            paragon[#paragon + 1] = "в этой зоне " .. px.paragonMapXP .. "% опыта"
        end
        if px.paragonX2Wasted then paragon[#paragon + 1] = "удвоение действует один раз" end
        if not px.paragonDataKnown then paragon[#paragon + 1] = "данные ещё загружаются" end
        local function describe(list)
            return #list > 0 and table.concat(list, ", ") or "Без бонусов"
        end
        return describe(items), describe(paragon)
    end
    function AP:GetEquippedAttuneProgress(gift)
        local result = AP:GetAttuneXPBonuses(gift)
        local list = {}
        local maxXpLeft = 0
        for slot = 1, 19 do
            local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
            if link then
                local eid = AP.ExtractItemId(link)
                if eid and AP:CanHeroAbsorb(eid, link) then
                    local st = AP:GetItemServerStatus(eid, link)
                    if not st.isCompleted and st.ipTier ~= nil and (st.ipNeed or 0) > 0 then
                        local left = math.max(0, (st.ipNeed or 0) - (st.ipXp or 0))
                        if left > 0 then
                            local nm, _, _, ilvl = GetItemInfo(link)
                            if left > maxXpLeft then maxXpLeft = left end
                            table.insert(list, {
                                slot = slot,
                                itemId = eid,
                                name = nm or ("Предмет #" .. eid),
                                ilvl = ilvl or 0,
                                ipTier = st.ipTier,
                                ipXp = st.ipXp or 0,
                                ipNeed = st.ipNeed or 0,
                                xpLeft = left,
                                pct = math.floor(((st.ipXp or 0) / st.ipNeed) * 100 + 0.5),
                            })
                        end
                    end
                end
            end
        end
        table.sort(list, function(a, b) return a.xpLeft < b.xpLeft end)
        result.items, result.count = list, #list
        result.worldLocked80 = AP.worldLocked80 or false
        result.worldLocked80Count = AP.worldLocked80Count or 0
        result.maxXpLeft = maxXpLeft
        result.questsToFinishAllNormal = math.ceil(maxXpLeft / result.normalXP)
        result.questsToFinishAllDungeon = math.ceil(maxXpLeft / result.dungeonXP)
        return result
    end

    local MP_RANGE_LBL = { "+1-5", "+6-10", "+11-15", "+16-20", "+21-25", "+26-30" }

    local function HydrateAtzFromNative()
        local atz = AP.serverAtz
        if type(atz) ~= "table" then
            atz = { loaded = false, on = false, week = 0, cap = 0, titan = 0, tit = {}, byId = {}, lastReqAt = 0 }
            AP.serverAtz = atz
        end
        if not atz.loaded then
            local nat = rawget(_G, "AttuneAtz")
            if type(nat) == "table" and nat.loaded then
                atz.on = (nat.on == true)
                atz.week = tonumber(nat.week) or 0
                atz.cap = tonumber(nat.cap) or 0
                atz.titan = tonumber(nat.titan) or 0
                atz.tit = {}
                if atz.on and type(nat.tit) == "table" then
                    for _, m in ipairs(nat.tit) do
                        if type(m) == "table" and m.id then
                            table.insert(atz.tit, {
                                t = "tit", key = "t" .. tostring(m.id), id = tonumber(m.id),
                                need = tonumber(m.need) or 0, state = tonumber(m.state) or 0,
                                elixir = tonumber(m.elixir) or 0, epic = tonumber(m.epic) or 0,
                                leg = tonumber(m.leg) or 0, tit = tonumber(m.tit) or 0,
                                tier2 = (m.tier2 == true),
                            })
                        end
                    end
                end
                atz.byId = {}
                if atz.on and type(nat.byId) == "table" then
                    for id, z in pairs(nat.byId) do
                        local zid = tonumber(id) or (type(z) == "table" and tonumber(z.id))
                        if zid and type(z) == "table" then
                            atz.byId[zid] = {
                                id = zid, total = tonumber(z.total) or 0,
                                rem = tonumber(z.rem) or 0, remT = tonumber(z.remT) or 0,
                                cat = tonumber(z.cat) or 6, frostN = tonumber(z.frostN) or 0,
                                frostT = tonumber(z.frostT) or 0, elixN = tonumber(z.elixN) or 0,
                                chestQ = tonumber(z.chestQ) or 1, stN = tonumber(z.stN) or 0,
                                stT = tonumber(z.stT) or 0,
                            }
                        end
                    end
                end
                atz.loaded = true
            end
        end
        return atz
    end

    function AP.ResolveAtzZoneName(zid)
        zid = tonumber(zid) or 0
        if zid <= 0 then return "Раздел" end
        local zm = AP.Data and AP.Data.Zones and AP.Data.Zones[zid]
        if zm and zm.name and zm.name ~= "" then return zm.name end
        local sz = AP.serverZones and AP.serverZones[zid]
        if sz and sz.name and sz.name ~= "" then return sz.name end
        local tn = rawget(_G, "AttuneAtlasTopName")
        if type(tn) == "table" and tn[zid] and tn[zid] ~= "" then return tn[zid] end
        local aaz = rawget(_G, "AAZ")
        if type(aaz) == "table" and aaz[zid] and aaz[zid] ~= "" then return aaz[zid] end
        if zid > 990000 and zid <= 990006 then
            return "Эпохальный ключ (" .. (MP_RANGE_LBL[zid - 990000] or tostring(zid - 990000)) .. ")"
        end
        return "Раздел #" .. tostring(zid)
    end

    function AP.IsAtzOverCap(frost)
        local atz = HydrateAtzFromNative()
        local cap = tonumber(atz.cap) or 0
        if cap <= 0 then return false end
        return ((tonumber(atz.week) or 0) + (tonumber(frost) or 0)) > cap
    end

    function AP.FormatRewardItemsSummary(m)
        if type(m) ~= "table" then return "награда" end
        local rew = {}
        local t2Tag = m.tier2 and " (II)" or ""
        if (m.frost or 0) > 0 then table.insert(rew, tostring(m.frost) .. " Эмбл. льда") end
        if (m.elixir or 0) > 0 then table.insert(rew, tostring(m.elixir) .. " эликс.") end
        if m.t == "zt" and (m.chestQ or 0) > 0 then
            local qLbl = (m.chestQ == 3 and "титан. сундук") or (m.chestQ == 2 and "лег. сундук") or "эпик. сундук"
            table.insert(rew, "1 " .. qLbl .. t2Tag)
        else
            if (m.epic or 0) > 0 then table.insert(rew, tostring(m.epic) .. " эпик" .. t2Tag) end
            if (m.leg or 0) > 0 then table.insert(rew, tostring(m.leg) .. " лег" .. t2Tag) end
            if (m.tit or 0) > 0 then table.insert(rew, tostring(m.tit) .. " титан" .. t2Tag) end
        end
        return (#rew > 0) and table.concat(rew, ", ") or "награда"
    end

    function AP:GetZoneAtzReward(zoneId)
        local atz = HydrateAtzFromNative()
        if not (atz.loaded and atz.on and zoneId) then return nil end
        local topMap = AP.Data and AP.Data.TopMap or {}
        local topId = topMap[zoneId] or zoneId
        local direct = atz.byId and (atz.byId[topId] or atz.byId[zoneId]) or nil
        local list = {}
        if direct and direct.stN ~= 9 then
            table.insert(list, direct)
        else
            for zid, z in pairs(atz.byId or {}) do
                if z and z.stN ~= 9 and (topMap[zid] or zid) == topId then
                    table.insert(list, z)
                end
            end
        end
        if #list == 0 then return nil end
        local fN, fT, eN, tot, rem, remT, chestQ, cat = 0, 0, 0, 0, 0, 0, 1, 6
        local closedN, closedT, claimedN, claimedT, claimableN, claimableT = true, true, true, true, false, false
        for _, z in ipairs(list) do
            tot = tot + (z.total or 0)
            rem = rem + (z.rem or 0)
            remT = remT + (z.remT or 0)
            fN = fN + (z.frostN or 0)
            fT = fT + (z.frostT or 0)
            eN = eN + (z.elixN or 0)
            if (z.chestQ or 0) > chestQ then chestQ = z.chestQ end
            if z.cat then cat = z.cat end
            if (z.rem or 0) > 0 then closedN = false end
            if (z.remT or 0) > 0 then closedT = false end
            if z.stN ~= 2 then claimedN = false end
            if z.stT ~= 2 then claimedT = false end
            if z.stN == 1 then claimableN = true end
            if z.stT == 1 then claimableT = true end
        end
        return {
            zoneId = topId, total = tot, rem = rem, remT = remT,
            cat = cat, tier2 = (cat == 2),
            frostN = fN, frostT = fT, elixN = eN, chestQ = chestQ,
            closedN = closedN, closedT = closedT,
            claimedN = claimedN, claimedT = claimedT,
            claimableN = claimableN, claimableT = claimableT,
            overCapN = claimableN and AP.IsAtzOverCap(fN) or false,
            overCapT = claimableT and AP.IsAtzOverCap(fT) or false,
        }
    end

    function AP:GetAllRewardsList()
        local ms = AP.serverMilestones or {}
        local atz = HydrateAtzFromNative()
        local zl = {}
        if atz.on then
            for _, z in pairs(atz.byId or {}) do
                if z and z.stN == 1 then
                    local over = AP.IsAtzOverCap(z.frostN)
                    local rec = {
                        t = "zn", key = "n" .. tostring(z.id), id = z.id, kind = 1,
                        zoneName = AP.ResolveAtzZoneName(z.id),
                        cat = z.cat or 6, catName = AP.ATZ_CAT_NAMES[z.cat or 6] or "Раздел",
                        total = z.total or 0, state = over and 4 or 1,
                        frost = z.frostN or 0, elixir = z.elixN or 0, chestQ = 0, tier2 = false,
                    }
                    rec.rewText = AP.FormatRewardItemsSummary(rec)
                    table.insert(zl, rec)
                end
                if z and z.stT == 1 then
                    local over = AP.IsAtzOverCap(z.frostT)
                    local rec = {
                        t = "zt", key = "T" .. tostring(z.id), id = z.id, kind = 2,
                        zoneName = AP.ResolveAtzZoneName(z.id),
                        cat = z.cat or 6, catName = AP.ATZ_CAT_NAMES[z.cat or 6] or "Раздел",
                        total = z.total or 0, state = over and 4 or 1,
                        frost = z.frostT or 0, elixir = 0, chestQ = z.chestQ or 1, tier2 = (z.cat == 2),
                    }
                    rec.rewText = AP.FormatRewardItemsSummary(rec)
                    table.insert(zl, rec)
                end
            end
            table.sort(zl, function(a, b)
                if a.state ~= b.state then return a.state < b.state end
                if (a.frost or 0) ~= (b.frost or 0) then return (a.frost or 0) > (b.frost or 0) end
                return a.key < b.key
            end)
        end

        local out = {}
        for _, r in ipairs(zl) do table.insert(out, r) end
        for _, m in ipairs(ms.list or {}) do
            local rec = {
                t = "atm", key = "m" .. tostring(m.id), id = m.id, kind = 0,
                need = m.need or 0, state = m.state or 0,
                elixir = m.elixir or 0, epic = m.epic or 0, leg = m.leg or 0, tit = m.tit or 0,
                tier2 = (m.tier2 == true), frost = 0,
            }
            rec.rewText = AP.FormatRewardItemsSummary(rec)
            table.insert(out, rec)
        end
        if atz.on then
            for _, m in ipairs(atz.tit or {}) do
                local rec = {
                    t = "tit", key = "t" .. tostring(m.id), id = m.id, kind = 3,
                    need = m.need or 0, state = m.state or 0,
                    elixir = m.elixir or 0, epic = m.epic or 0, leg = m.leg or 0, tit = m.tit or 0,
                    tier2 = (m.tier2 == true), frost = 0,
                }
                rec.rewText = AP.FormatRewardItemsSummary(rec)
                table.insert(out, rec)
            end
        end
        return out
    end

    function AP:GetMilestonesSummary()
        local ms = AP.serverMilestones or {}
        local atz = HydrateAtzFromNative()
        local gCnt = tonumber(rawget(_G, "CustomAttuneAbsorbedCount")) or 0
        local msAcc = tonumber(ms.accCount) or (ms.loaded and tonumber(ms.count) or 0) or 0
        local done = (gCnt > 0 and gCnt)
            or (msAcc > 0 and msAcc)
            or (AP.serverSummary and (AP.serverSummary.acc or AP.serverSummary.doneBase))
            or 0
        local titanDone = tonumber(atz.titan) or 0

        local claimableMs, gotMs, nextM = 0, 0, nil
        for _, m in ipairs(ms.list or {}) do
            if m.state == 1 then
                claimableMs = claimableMs + 1
            elseif m.state == 2 then
                gotMs = gotMs + 1
            elseif m.state == 0 and (m.need or 0) > done then
                if (not nextM) or m.need < nextM.need then
                    nextM = m
                end
            end
        end

        local claimableTit, gotTit, nextTitM = 0, 0, nil
        local claimableZone, capBlockedZone = 0, 0
        if atz.on then
            for _, m in ipairs(atz.tit or {}) do
                if m.state == 1 then
                    claimableTit = claimableTit + 1
                elseif m.state == 2 then
                    gotTit = gotTit + 1
                elseif m.state == 0 and (m.need or 0) > titanDone then
                    if (not nextTitM) or m.need < nextTitM.need then
                        nextTitM = m
                    end
                end
            end
            for _, z in pairs(atz.byId or {}) do
                if z and z.stN == 1 then
                    if AP.IsAtzOverCap(z.frostN) then capBlockedZone = capBlockedZone + 1
                    else claimableZone = claimableZone + 1 end
                end
                if z and z.stT == 1 then
                    if AP.IsAtzOverCap(z.frostT) then capBlockedZone = capBlockedZone + 1
                    else claimableZone = claimableZone + 1 end
                end
            end
        end

        local totalClaimable = claimableMs + claimableTit + claimableZone
        local cap = tonumber(atz.cap) or 0
        local week = tonumber(atz.week) or 0
        return {
            loaded = (ms.loaded == true) or (atz.loaded == true),
            claimable = totalClaimable,
            claimableMs = claimableMs,
            claimableTit = claimableTit,
            claimableZone = claimableZone,
            capBlockedZone = capBlockedZone,
            done = done,
            gotMs = gotMs,
            gotTit = gotTit,
            nextNeed = nextM and nextM.need or nil,
            nextRemain = nextM and math.max(0, nextM.need - done) or nil,
            nextMilestone = nextM,
            totalMilestones = #(ms.list or {}),
            atzLoaded = atz.loaded == true,
            atzOn = atz.on == true,
            atzWeek = week,
            atzCap = cap,
            atzLeft = (cap > 0) and math.max(0, cap - week) or 0,
            titanDone = titanDone,
            nextTitNeed = nextTitM and nextTitM.need or nil,
            nextTitRemain = nextTitM and math.max(0, nextTitM.need - titanDone) or nil,
            nextTitMilestone = nextTitM,
            totalTitMilestones = #(atz.tit or {}),
        }
    end

    function AP:GetAbsorbedAccountStats()
        local getFn = rawget(_G, "CustomAttuneGetStats")
        if type(getFn) == "function" then
            local ok, statsTotal, statsCount, statOrder, statNameFn = pcall(getFn)
            if ok then
                return {
                    loaded = (_G.ATC_StatsLoaded == true),
                    statsTotal = statsTotal or {},
                    statsCount = statsCount or 0,
                    statOrder = statOrder or AP.STAT_ORDER,
                    statNameFn = statNameFn,
                    summary = AP.serverSummary,
                }
            end
        end
        return {
            loaded = (_G.ATC_StatsLoaded == true),
            statsTotal = {},
            statsCount = rawget(_G, "CustomAttuneAbsorbedCount") or 0,
            statOrder = AP.STAT_ORDER,
            summary = AP.serverSummary,
        }
    end

    function AP:GetAccountCatalogSummary()
        local s = AP.serverSummary
        local mw = AP.mentorWhere
        local doneBase = (s and s.doneBase) or (mw and mw.heroCat) or rawget(_G, "CustomAttuneAbsorbedCount") or 0
        local totalBase = (s and s.totalBase) or (mw and mw.catalog) or 0
        local pctBase = (totalBase > 0) and math.floor((doneBase / totalBase) * 100 + 0.5) or 0
        return {
            loaded = (s ~= nil),
            doneBase = doneBase,
            totalBase = totalBase,
            pctBase = pctBase,
            acc = (s and s.acc) or doneBase,
            hero = (s and s.hero) or doneBase,
            v2 = (s and s.v2) == true,
        }
    end

    function AP:GetParagonInfo()
        local sd = rawget(_G, "serverData")
        local p = AP.paragon or {}
        local mw = AP.mentorWhere
        local lvl, cur, mx = p.level or 0, p.curXP or 0, p.maxXP or 0
        local loaded = (p.loaded == true) or (mw ~= nil)
        if type(sd) == "table" and ((tonumber(sd.level) or 0) > 0 or (tonumber(sd.expMax) or 0) > 0) then
            lvl = tonumber(sd.level) or lvl
            cur = tonumber(sd.experience) or cur
            mx = tonumber(sd.expMax) or mx
            loaded = true
        end
        return {
            loaded = loaded,
            level = lvl,
            curXP = cur,
            maxXP = mx,
            pct = (mx > 0) and math.floor((cur / mx) * 100 + 0.5) or 0,
            guildPct = (type(IsInGuild) == "function" and not IsInGuild()) and 0 or (AP.guildAttuneBonusPct or 0),
            worldLocked80 = AP.worldLocked80 or false,
            worldLocked80Count = AP.worldLocked80Count or 0,
            extraKind = (mw and mw.extraKind) or 1,
        }
    end

    function AP:GetPlayerSpecInfo()
        local _, classFile = UnitClass("player")
        local pl = rawget(_G, "PrimeLegion")
        local grp = (type(GetActiveTalentGroup) == "function" and GetActiveTalentGroup()) or 1
        if pl and type(pl.IsActive) == "function" and pl.IsActive() then
            return {
                isCustomLegion = true,
                classFile = classFile or "",
                spec = pl.spec,
                specName = tostring(pl.spec or classFile or "Legion"),
                activeGroup = grp,
            }
        end
        local bestName, bestPts, bestIdx = nil, -1, 0
        if type(GetTalentTabInfo) == "function" then
            for tab = 1, 3 do
                local ok, tName, _, pts = pcall(GetTalentTabInfo, tab, false, false, grp)
                if ok and tName and (tonumber(pts) or 0) > bestPts then
                    bestPts = tonumber(pts) or 0
                    bestName = tName
                    bestIdx = tab
                end
            end
        end
        return {
            isCustomLegion = false,
            classFile = classFile or "",
            spec = bestIdx,
            specName = bestName or (classFile or ""),
            points = math.max(0, bestPts),
            activeGroup = grp,
        }
    end

    function AP:GetInspectTradeCandidates(ctx)
        local out = {}
        local function scanView(viewTbl, sourceTag, linkGetter)
            for slot, rec in pairs(viewTbl or {}) do
                local okLk, lk = pcall(linkGetter, slot)
                if okLk and lk then
                    local eid = AP.ExtractItemId(lk)
                    if eid and AP:CanHeroAbsorb(eid, lk) then
                        local info = AP:GetItemInfo(eid, lk)
                        local oTier = rec.tier or 0
                        if info and (not info.isCompleted) and (oTier > info.doneTier) then
                            local oPct = AP.TIER_PCT[oTier] or 20
                            info.viewCtx = sourceTag
                            info.slot = slot
                            info.link = lk
                            info.instanceTier = oTier
                            info.instanceTierName = AP.TIER_NAMES[oTier] or AP.TIER_NAMES[0]
                            info.gainNowPct = math.max(0, oPct - (info.curPct or 0))
                            info.gainNowStats = math.floor((info.coreStatsSum or 0) * (info.gainNowPct / 100) + 0.5)
                            info.canGainNow = true
                            table.insert(out, info)
                        end
                    end
                end
            end
        end
        if (not ctx or ctx == "TRADE") and type(GetTradeTargetItemLink) == "function" then
            scanView(AP.forgeViewTrade, "TRADE", function(sl) return GetTradeTargetItemLink(sl + 1) end)
        end
        if (not ctx or ctx == "TRADEP") and type(GetTradePlayerItemLink) == "function" then
            scanView(AP.forgeViewPlayerTrade, "TRADEP", function(sl) return GetTradePlayerItemLink(sl + 1) end)
        end
        if (not ctx or ctx == "INSPECT") and type(GetInventoryItemLink) == "function" then
            local unit = (_G.InspectFrame and _G.InspectFrame.unit) or "target"
            if UnitExists and UnitExists(unit) then
                scanView(AP.forgeViewInspect, "INSPECT", function(sl) return GetInventoryItemLink(unit, sl) end)
            end
        end
        table.sort(out, function(a, b) return (a.gainNowStats or 0) > (b.gainNowStats or 0) end)
        return out
    end
end

-- ============================================================================
-- Module 5: Server Packet Listeners, Safe Warmer & Slash Command (/ap)
-- ============================================================================
do
    local warmQueue = {}
    local warmRetry = {}
    local warmPass = 0
    local warmZoneQueue = {}
    local warmZoneIdx = 1
    local warmActive = false
    local warmZoneActive = false
    local warmCacheOnly = false
    local warmIdx = 1
    local warmAnyChanged = false
    local warmDriver = CreateFrame("Frame")
    warmDriver:Hide()
    warmDriver.acc = 0

    local function BuildWarmQueue(autoMode)
        warmQueue = {}
        warmRetry = {}
        warmPass = 0
        warmIdx = 1
        warmAnyChanged = false
        local items = AP.Data and AP.Data.Items
        local zones = AP.Data and AP.Data.Zones or {}
        if not items then return end
        local svStats = AttuneParserDB and AttuneParserDB.itemStats or {}
        local instItemSet = {}
        local zi = AP.Data and AP.Data.ZoneItems or {}
        for zid, list in pairs(zi) do
            local zm = zones[zid]
            if zm and zm.exp and zm.exp > 0 and type(list) == "table" then
                for _, eid in ipairs(list) do instItemSet[eid] = true end
            end
        end
        for eid in pairs(instItemSet) do
            -- Never fire background WDB queries on custom Prime items (>56000); PrimeCacheWarmer skips them too
            if items[eid] and not (autoMode and eid > 56000) then
                local rawSv = svStats[eid]
                local sv = rawSv and AP.UnpackSavedItemStat(rawSv) or nil
                local needRefresh = (not sv) or (sv.eqLoc == nil) or ((sv.coreSum or 0) <= 0 and sv.clsScanned ~= true and sv.statsScanned ~= true)
                if needRefresh then
                    local rec = AP.ParseItemRecord(eid)
                    if (not rec.statsKnown or not rec.invKnown or (sv and (sv.coreSum or 0) <= 0 and sv.clsScanned ~= true and sv.statsScanned ~= true)) and not rec.noAttune then
                        table.insert(warmQueue, eid)
                    end
                end
            end
        end
    end

    local function NameJitter(maxSec)
        local nm = (type(UnitName) == "function" and UnitName("player")) or ""
        local h = 7
        for i = 1, #nm do h = (h * 31 + string.byte(nm, i)) % 100000 end
        return (h % math.max(1, math.floor((maxSec or 1) * 1000))) / 1000
    end

    local function BuildWarmZoneQueue()
        warmZoneQueue = {}
        warmZoneIdx = 1
        local zones = AP.Data and AP.Data.Zones or {}
        local zi = AP.Data and AP.Data.ZoneItems or {}
        for zid, zMeta in pairs(zones) do
            if zMeta.exp and zMeta.exp > 0 and zi[zid] then
                table.insert(warmZoneQueue, { id = zid, isRaid = zMeta.isRaid and true or false, exp = zMeta.exp })
            end
        end
        table.sort(warmZoneQueue, function(a, b)
            if a.isRaid ~= b.isRaid then return a.isRaid end
            if a.exp ~= b.exp then return a.exp > b.exp end
            return a.id < b.id
        end)
    end

    function AP:IsStoreCacheBusy()
        local sf = rawget(_G, "StoreFrame")
        if type(sf) == "table" and type(sf.IsShown) == "function" and sf:IsShown() then
            return true
        end
        local psf = rawget(_G, "PrimeStoreFrame")
        if type(psf) == "table" and type(psf.IsShown) == "function" and psf:IsShown() then
            return true
        end
        local cw = rawget(_G, "PrimeCacheWarmer")
        if type(cw) == "table" then
            if type(cw.Busy) == "function" then
                local okB, busyB = pcall(cw.Busy)
                if okB and busyB then return true end
            end
            if type(cw.StoreBusy) == "function" then
                local ok, busy = pcall(cw.StoreBusy)
                if ok and busy then return true end
            end
            if type(cw.Running) == "function" then
                local okR, run = pcall(cw.Running)
                if okR and run then return true end
            end
        end
        return false
    end

    local function ClearWarmupWait(frame)
        if frame.wakeEvent then
            frame:UnregisterEvent(frame.wakeEvent)
            frame.wakeEvent = nil
            frame:SetScript("OnEvent", nil)
        end
    end

    local function ResumeWarmup(frame)
        ClearWarmupWait(frame)
        frame:Show()
    end

    -- Only lockdown guarantees a future PLAYER_REGEN_ENABLED. The unit
    -- combat flag can linger briefly after that event has already fired.
    function AP.CanWarmCache(frame, allowInstance)
        local event
        if AP.IsCombatLocked() then
            event = "PLAYER_REGEN_ENABLED"
        elseif not allowInstance and IsInInstance and IsInInstance() then
            event = "PLAYER_ENTERING_WORLD"
        else
            return not AP.IsInCombat() and not AP:IsStoreCacheBusy()
        end
        frame.wakeEvent = event
        frame:SetScript("OnEvent", ResumeWarmup)
        frame:RegisterEvent(event)
        frame:Hide()
        return false
    end

    function AP.StopCacheWarmup(frame)
        frame:Hide()
        ClearWarmupWait(frame)
    end

    warmDriver:SetScript("OnUpdate", function(self, elapsed)
        self.acc = self.acc + (elapsed or 0)

        -- Phase 1: pre-warm instance zone analyses gently 1 zone per tick (0.06s) when explicitly triggered
        if warmZoneActive then
            if self.acc < 0.06 then return end
            self.acc = 0
            if not AP.CanWarmCache(self, true) then return end
            if warmZoneIdx <= #warmZoneQueue then
                local z = warmZoneQueue[warmZoneIdx]
                warmZoneIdx = warmZoneIdx + 1
                AP:GetZoneAnalysis(z.id, { diffId = nil, isRaid = z.isRaid, exp = z.exp, scope = "hero" })
                return
            else
                warmZoneActive = false
                if not warmActive then
                    self:Hide()
                end
                return
            end
        end

        if self.acc < 0.30 then return end
        self.acc = 0

        if not warmActive then
            self:Hide()
            return
        end

        if warmIdx > #warmQueue then
            if (not warmCacheOnly) and #warmRetry > 0 and warmPass < 2 then
                -- Phase 2: harvest items whose WDB cache populated after SetHyperlink
                warmPass = warmPass + 1
                warmQueue = warmRetry
                warmRetry = {}
                warmIdx = 1
                self.acc = -0.90
                return
            end
            warmActive = false
            warmCacheOnly = false
            warmRetry = {}
            self:Hide()
            if type(AttuneParserDB) == "table" then
                local bi = AP.Data and AP.Data.BuildInfo
                AttuneParserDB.warmDoneVer = (bi and bi.items) or AP.VERSION
            end
            if warmAnyChanged then
                warmAnyChanged = false
                AP:InvalidateCaches(true)
            end
            AP:Fire("SCAN_COMPLETE", #warmQueue)
            return
        end

        -- Guard against 32-bit #134 crashes: pause strictly in combat, instances, or Store warming
        if not AP.CanWarmCache(self, false) then return end

        local processed = 0
        AttuneParserDB = AttuneParserDB or {}
        AttuneParserDB.itemStats = AttuneParserDB.itemStats or {}

        while warmIdx <= #warmQueue and processed < 6 do
            local eid = warmQueue[warmIdx]
            warmIdx = warmIdx + 1
            processed = processed + 1

            local name = GetItemInfo(eid)
            if name then
                local ext = AP.ExtractLiveStatsAndMeta(eid, nil)
                if ext then
                    ext.statsScanned = true
                    AP.SaveItemStatCompact(eid, ext)
                    AP._mem.itemMetaCache[eid] = nil
                    if AP._mem.absorbCache then AP._mem.absorbCache()[eid] = nil end
                    warmAnyChanged = true
                end
            elseif not warmCacheOnly then
                -- Touch SetHyperlink only gently on explicit manual scans (never spam CMSG_ITEM_QUERY_SINGLE on /reload)
                local tip = _G.AttuneParserScanTip
                if tip then
                    tip:SetOwner(UIParent, "ANCHOR_NONE")
                    tip:ClearLines()
                    pcall(function() tip:SetHyperlink("item:" .. eid) end)
                    tip:Hide()
                end
                if warmPass < 2 then
                    warmRetry[#warmRetry + 1] = eid
                end
            end
        end

        if warmIdx > #warmQueue and #warmRetry == 0 and warmAnyChanged then
            warmAnyChanged = false
            AP:InvalidateCaches(true)
            AP:Fire("SCAN_PROGRESS", #warmQueue, #warmQueue)
        end
    end)

    function AP:StartZonePrewarm()
        if warmZoneActive then return #warmZoneQueue end
        if #warmZoneQueue == 0 then BuildWarmZoneQueue() end
        if #warmZoneQueue == 0 then return 0 end
        if warmZoneIdx > #warmZoneQueue then warmZoneIdx = 1 end
        warmZoneActive = true
        ResumeWarmup(warmDriver)
        return #warmZoneQueue
    end

    function AP:WarmItemStatsFromCache(eid)
        eid = AP.ExtractItemId(eid)
        if not eid then return false end
        if AP.IsInCombat() then return false end
        local name = GetItemInfo(eid)
        if not name then return false end
        local ext = AP.ExtractLiveStatsAndMeta(eid, nil)
        if not ext then return false end
        AP.SaveItemStatCompact(eid, ext)
        AP._mem.itemMetaCache[eid] = nil
        if AP._mem.absorbCache then AP._mem.absorbCache()[eid] = nil end
        AP:InvalidateItemStatus(eid)
        return true
    end

    local zoneStubTouched = {}
    local zoneStubChecked = {}
    local zoneStubRunning = {}

    function AP:WarmZoneUncachedStubs(zoneId, onDone, waveNum)
        if not zoneId then return false end
        local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneId]) or zoneId
        waveNum = waveNum or 1
        if waveNum > 3 then
            zoneStubChecked[topId] = true
            zoneStubRunning[topId] = nil
            return false
        end
        if waveNum == 1 and (zoneStubChecked[topId] or zoneStubRunning[topId]) then
            return false
        end
        if AP.IsInCombat() or AP:IsStoreCacheBusy() then
            return false
        end
        local inInst = (type(IsInInstance) == "function") and select(1, IsInInstance()) or false

        local pool = {}
        local staticList = AP.Data and AP.Data.ZoneItems and AP.Data.ZoneItems[topId]
        if staticList then
            for _, eid in ipairs(staticList) do pool[eid] = true end
        end
        local srvItems = AP.serverZoneItems and AP.serverZoneItems[topId]
        if srvItems then
            for eid in pairs(srvItems) do pool[eid] = true end
        end

        local svStats = AttuneParserDB and AttuneParserDB.itemStats or {}
        local cachedFixed = 0
        local toTouch = {}
        for eid in pairs(pool) do
            local rec = AP.ParseItemRecord(eid)
            if rec and (not rec.noAttune) and (not rec.allowCls or rec.allowCls <= 0) then
                local usable = AP:CanHeroAbsorb(eid)
                if usable then
                    local gNm = (type(GetItemInfo) == "function") and GetItemInfo(eid) or nil
                    if gNm then
                        local rawSv = svStats[eid]
                        local sv = rawSv and AP.UnpackSavedItemStat(rawSv) or nil
                        if (not rec.statsKnown or (sv and sv.clsScanned ~= true)) and cachedFixed < 40 then
                            if AP:WarmItemStatsFromCache(eid) then
                                cachedFixed = cachedFixed + 1
                            end
                        end
                    elseif (not inInst) and (not zoneStubTouched[eid]) and #toTouch < 20 then
                        toTouch[#toTouch + 1] = eid
                    end
                end
            end
        end

        if cachedFixed > 0 then
            AP:InvalidateZoneCache(topId)
            if type(onDone) == "function" then
                AP.After(0.05, onDone, "ap_zstub_cb_" .. tostring(topId))
            end
        end

        if #toTouch == 0 then
            if not inInst then zoneStubChecked[topId] = true end
            zoneStubRunning[topId] = nil
            return cachedFixed > 0
        end

        zoneStubRunning[topId] = true
        local tip = _G.AttuneParserScanTip
        if tip and type(tip.SetHyperlink) == "function" then
            for _, eid in ipairs(toTouch) do
                zoneStubTouched[eid] = true
                tip:SetOwner(UIParent, "ANCHOR_NONE")
                tip:ClearLines()
                pcall(function() tip:SetHyperlink("item:" .. eid) end)
                tip:Hide()
            end
        else
            for _, eid in ipairs(toTouch) do zoneStubTouched[eid] = true end
        end

        AP.After(0.75, function()
            zoneStubRunning[topId] = nil
            if AP.IsInCombat() then return end
            local changed = false
            for _, eid in ipairs(toTouch) do
                if type(GetItemInfo) == "function" and GetItemInfo(eid) then
                    if AP:WarmItemStatsFromCache(eid) then
                        changed = true
                    else
                        if AP._mem.absorbCache then AP._mem.absorbCache()[eid] = nil end
                        changed = true
                    end
                end
            end
            if changed then
                AP:InvalidateZoneCache(topId)
                if type(onDone) == "function" then pcall(onDone) end
            end
            if #toTouch >= 20 and waveNum < 3 then
                AP:WarmZoneUncachedStubs(topId, onDone, waveNum + 1)
            else
                zoneStubChecked[topId] = true
            end
        end, "ap_zstub_wave_" .. tostring(topId))
        return true
    end

    function AP:StartBackgroundScan(autoMode)
        if autoMode then
            local bi = AP.Data and AP.Data.BuildInfo
            local curVer = (bi and bi.items) or AP.VERSION
            -- Fast-exit with ZERO GetItemInfo/WDB queries when current DB version was already scanned
            if type(AttuneParserDB) == "table" and AttuneParserDB.warmDoneVer == curVer then
                return 0
            end
        end
        local cacheOnly = autoMode == true
        if warmActive and (cacheOnly or not warmCacheOnly) then return #warmQueue end
        if warmCacheOnly ~= cacheOnly or #warmQueue == 0 or warmIdx > #warmQueue then
            if warmAnyChanged then AP:InvalidateCaches(true) end
            BuildWarmQueue(cacheOnly)
        end
        if #warmQueue == 0 then
            warmActive = false
            if not warmZoneActive then AP.StopCacheWarmup(warmDriver) end
            if type(AttuneParserDB) == "table" then
                local bi = AP.Data and AP.Data.BuildInfo
                AttuneParserDB.warmDoneVer = (bi and bi.items) or AP.VERSION
            end
            return 0
        end
        warmCacheOnly = cacheOnly
        warmActive = true
        if not warmZoneActive then
            ResumeWarmup(warmDriver)
        end
        return #warmQueue
    end

    function AP:StopBackgroundScan()
        AP.Cancel("ap_bg_stats_scan")
        warmActive = false
        if not warmZoneActive then AP.StopCacheWarmup(warmDriver) end
    end

    function AP:GetScanProgress()
        return warmActive, math.max(0, warmIdx - 1), #warmQueue
    end

    -- Server packet queue for throttled zone, item & spawn queries
    local srvReqQueue = {}
    local sentClaims = { ACMSG_ATM_CLAIM = {}, ACMSG_ATZ_CLAIM = {} }
    local claimWait = 1.75
    local claimTimeout = 8
    -- A sent query is not proof of receipt. Only retry on renewed demand,
    -- never from a repeating timer. A valid empty response is also cached.
    local atlasReadAt = { ACMSG_ATC_ZONE = {}, ACMSG_ATC_ITEM = {}, ACMSG_ATC_SPAWNS = {} }
    local function AwaitingAtlas(prefix, id)
        local sentAt = atlasReadAt[prefix][id]
        return sentAt and GetTime() - sentAt < 30
    end
    local creatureRequested = {}
    local nextCacheSweep = 0
    local function NeedCreature(id)
        if not id or id <= 0 then return false end
        local mark = creatureRequested[id]
        return not mark or (type(mark) == "number" and GetTime() >= mark)
    end
    local milestoneTmp = nil
    local atzTitTmp = nil
    local atzListTmp = nil
    local questQueriedOnce = false
    local function HasPrimeTransport()
        if type(SendServerMessage) == "function" then return true end
        if type(SendAddonMessage) == "function" then
            local me = type(UnitName) == "function" and UnitName("player")
            if me and me ~= "" then return true end
        end
        return false
    end

    local lastOpcodeSentAt, readSerial = {}, {}
    -- Only deduplicate state reads. Different IDs, claims, trades and settings
    -- must never disappear because another addon sent the same prefix.
    local syncFloor = {
        ACMSG_ATC_SUMMARY = 2.1, ACMSG_ATC_ZONES = 3.1,
        ACMSG_ATM_LIST = 3.1, ACMSG_ATZ_LIST = 3.1,
        ACMSG_WH_SYNC = 3.1, ACMSG_WB_CD = 2.1, ACMSG_IB_WORN = 0.35,
        ACMSG_FORGE_SYNC = 2, ACMSG_FORGE_GSYNC = 1.5, ACMSG_ATTUNE_STATS_REQUEST = 2,
        ACMSG_ATTUNE_SYNC = 2, ACMSG_AS_REQ = 3.1, ACMSG_AAMASK_REQ = 3.1,
        ACMSG_AAQUAL_REQ = 3.1, ACMSG_AAORDER_REQ = 3.1, ACMSG_AABOE_REQ = 3.1,
        ACMSG_PETLOOT = 3.1, ACMSG_MPLUS_VAULT = 3.1, ACMSG_SSOCK_SYNC = 6,
        ACMSG_IPROG_SYNC = 2,
        ACMSG_IB_OPEN = 1, ACMSG_RB_OPEN = 0.35, ACMSG_BAGUM_OPEN = 0.8,
        ACMSG_PARAGON_DATA_REQUEST = 5, ACMSG_WV2_INFO = 1.1,
    }
    -- Prefix alone is ambiguous for e.g. PETLOOT state vs take and
    -- TALORIAN get vs buff. Only these exact payloads represent reads.
    local readBodies = {
        ACMSG_PETLOOT = "state", ACMSG_TALORIAN = "get", ACMSG_PRIMERET = "get",
        ACMSG_GOLDVAULT = "get", ACMSG_PEPE = "req",
        ACMSG_DUNGEON_LEVEL_INFO_REQUEST = "", ACMSG_AOE_LOOT_TOGGLE = "",
    }
    local function IsStateRead(prefix, body)
        -- Request IDs in these two packets do not select a different object.
        if prefix == "ACMSG_PARAGON_DATA_REQUEST" or prefix == "ACMSG_WV2_INFO" then return true end
        local expected = readBodies[prefix]
        if expected then return (body or "") == expected end
        return syncFloor[prefix] and (body == nil or body == "")
    end
    function AP:GetLastReadAt(prefix, body)
        if IsStateRead(prefix, body) then return lastOpcodeSentAt[prefix] end
    end
    -- Multiple calls (including companion actions) may share one GetTime().
    function AP:GetReadSerial(prefix, body)
        if IsStateRead(prefix, body) then return readSerial[prefix] or 0 end
    end
    local function DropQueuedRead(prefix, body)
        if body == "" then body = nil end
        for i = #srvReqQueue, 1, -1 do
            local q = srvReqQueue[i]
            if q.p == prefix and q.b == body then table.remove(srvReqQueue, i) end
        end
    end
    -- One most recent value per operation. Callers explicitly opt into
    -- comparisons. Never drop a trade, claim, bid or item operation here.
    local watched = {
        ACMSG_AH_OPEN = true, ACMSG_DUNGEON_LEVEL_SET = true, ACMSG_MPLUS_DLEVEL = true,
        ACMSG_MPLUS_EPIC = true, ACMSG_TALORIAN = true, ACMSG_PRIMERET = true,
        ACMSG_PEPE = true, ACMSG_PETLOOT = true, ACMSG_SFORGE_APPLY = true,
        ACMSG_AAMASK_SET = true, ACMSG_AAQUAL_SET = true, ACMSG_AABOE_SET = true,
        ACMSG_AAORDER_SET = true, ACMSG_AS_ACTIVE_SET = true, ACMSG_AS_CONFIRM_SET = true,
        ACMSG_AS_SRC_SET = true, ACMSG_AS_QMASK_SET = true, ACMSG_AOE_LOOT_TOGGLE = true,
        ACMSG_AUTOABSORB_OFF = "absorb", ACMSG_AUTOABSORB_ON = "absorb",
        ACMSG_PERK_ACTIVATE = "perk", ACMSG_PERK_DEACTIVATE = "perk",
        ACMSG_ACTIVATE_SPEC = true,
        ACMSG_IPROG_QUERY = "progress", ACMSG_IPROG_DQ = "progress", ACMSG_IPROG_DO = "progress",
    }
    local lastCommand = {}
    local function CommandKey(prefix, body)
        if prefix == "ACMSG_TALORIAN" and body == "buff" then return "talBuff" end
        local key = watched[prefix]
        return key == true and prefix or key
    end
    function AP:RecentCommand(prefix, body, interval, link)
        local last = lastCommand[CommandKey(prefix, body)]
        if not last or last.prefix ~= prefix or (body ~= nil and tostring(body) ~= last.body) then return false end
        if link and last.link ~= link then return false end
        local age = GetTime() - last.at
        return age >= 0 and age < interval
    end
    function AP:SendSetting(prefix, body)
        if self:RecentCommand(prefix, body, 0.5) then return true end
        return AP.SendPrimeMessage(prefix, body)
    end
    function AP._observeSync(prefix, now, body, native)
        if native and prefix == "ACMSG_IPROG_ALL" and AP.serverSync and AP.serverSync.onNativeForgeAll then
            AP.serverSync.onNativeForgeAll(now)
        end
        if native and prefix == "ACMSG_AH_BID" then
            AP:Fire("NATIVE_AUCTION_BID", body, now)
            return
        end
        local key = CommandKey(prefix, body)
        if key and not IsStateRead(prefix, body) then
            local rec = { prefix = prefix, body = tostring(body or ""), at = now }
            if key == "progress" and type(GetContainerItemLink) == "function" then
                local bag, slot = rec.body:match("^(%d+):(%d+)$")
                if bag then
                    local ok, link = pcall(GetContainerItemLink, tonumber(bag), tonumber(slot))
                    if ok then rec.link = link end
                end
            end
            lastCommand[key] = rec
        end
        if prefix == "ACMSG_ATC_CACHE" then
            -- Native prewarming can span the whole catalogue. Retain external
            -- IDs briefly and respect the server's 60-response batch limit.
            if now >= nextCacheSweep then
                for id, mark in pairs(creatureRequested) do
                    if type(mark) == "number" and now >= mark then creatureRequested[id] = nil end
                end
                nextCacheSweep = now + 30
            end
            local count = 0
            for value in tostring(body or ""):gmatch("[^;]+") do
                local id = tonumber(value)
                if id and id > 0 then
                    if creatureRequested[id] ~= true then
                        creatureRequested[id] = native and (now + 30) or true
                    end
                    count = count + 1
                    if count >= 60 then break end
                end
            end
            return
        end
        local atlas = atlasReadAt[prefix]
        if atlas then
            local id = tonumber(body)
            if id and id > 0 then
                atlas[id] = now
                DropQueuedRead(prefix, tostring(id))
            end
            return
        end
        if not IsStateRead(prefix, body) then return end
        DropQueuedRead(prefix, body)
        lastOpcodeSentAt[prefix] = now
        readSerial[prefix] = (readSerial[prefix] or 0) + 1
        -- The optional ServerSync module owns the longer passive refresh
        -- interval. Start it on dispatch, never when a job is merely queued.
        local ss = AP.serverSync
        if prefix == "ACMSG_WH_SYNC" and ss and ss.wh then ss.wh.lastReqAt = now end
        if ss and ss.wb then
            if prefix == "ACMSG_WB_CD" then ss.wb.lastReq = now end
            if prefix == "ACMSG_WV2_INFO" and tonumber(body) then
                ss.wb.expectedWave = tostring(body)
                ss.wb.pendingWave, ss.wb.trailerExpected = nil, nil
            end
        end
    end
    local function RecentlySent(prefix, interval, now)
        local last = lastOpcodeSentAt[prefix]
        return interval and interval > 0 and last and now >= last and now - last < interval
    end
    function AP.SendPrimeMessage(prefix, body)
        if not prefix then return false end
        if type(SendServerMessage) ~= "function" then
            return AP.SendServerWhisp(prefix, body ~= nil and tostring(body) or "")
        end
        local ok, result
        if body ~= nil then
            ok, result = CallTransport(SendServerMessage, prefix, tostring(body))
        else
            ok, result = CallTransport(SendServerMessage, prefix)
        end
        if ok then
            AP._lastAddonWhispAt = GetTime()
            AP._observeSync(prefix, AP._lastAddonWhispAt, body)
        end
        return ok, result
    end

    local lastSyncTs, lastManualSync, lastTopSync = -math.huge, -math.huge, -math.huge
    local lastAutoPewSyncAt = -math.huge

    function AP:RequestRaidInfoSync(interval)
        if type(RequestRaidInfo) ~= "function" then return false end
        local now = GetTime()
        if now - lastRaidInfoAt < (interval or 30) then return false end
        if not CallTransport(RequestRaidInfo) then return false end
        lastRaidInfoAt = now
        return true
    end

    local function RequestCompletedQuests()
        if type(QueryQuestsCompleted) ~= "function" then return end
        local now = GetTime()
        if now - lastQuestQueryAt < 15 then return end
        if CallTransport(QueryQuestsCompleted) then
            questQueriedOnce, lastQuestQueryAt = true, now
        end
    end
    local zoneReqFrame = CreateFrame("Frame")
    zoneReqFrame:Hide()
    zoneReqFrame.acc = 0
    zoneReqFrame.wait = 0.52
    function AP.IsServerWorkBusy()
        return (AP.IsValdrisBusy and AP.IsValdrisBusy(false, 0))
           or (AP.aucEngine and AP.aucEngine.state ~= "IDLE")
           or (AP.serverSync and AP.serverSync.ibSplit and AP.serverSync.ibSplit.running)
    end
    local function SyncBusy(now)
        return now < (AP._whisperHoldUntil or 0)
           or (now - (AP._lastAddonWhispAt or 0)) < 0.46
           or AP.IsServerWorkBusy()
    end
    zoneReqFrame:SetScript("OnUpdate", function(self, elapsed)
        self.acc = self.acc + (elapsed or 0)
        if self.acc < (self.wait or 0.52) then return end
        self.acc = 0
        if #srvReqQueue == 0 then self.wait = 0.52; self:Hide(); return end
        if AP.IsInCombat() then return end
        local now = GetTime()
        if SyncBusy(now) then
            self.acc = self.wait - 0.1
            return
        end
        local req = table.remove(srvReqQueue, 1)
        if req then
            if req.needed and not req.needed() then return end
            -- A native query may have run while we waited behind another job.
            if RecentlySent(req.p, req.cooldown, now) then return end
            if req.p == "ACMSG_WB_CD" and RecentlySent("ACMSG_WV2_INFO", 1.2, now) then
                -- A full WaveTrial reply may cover this read. Let other jobs
                -- pass, but don't wait indefinitely for a missing trailer.
                req.waveDeadline = req.waveDeadline or now + 1.1
                if now < req.waveDeadline then
                    table.insert(srvReqQueue, req)
                    return
                end
            end
            if req.p == "ACMSG_ATC_CACHE" then
                -- A native batch may cover only some of the requested models.
                local remaining = {}
                for id in req.b:gmatch("%d+") do
                    if creatureRequested[tonumber(id)] == "queued" then remaining[#remaining + 1] = id end
                end
                if #remaining == 0 then return end
                req.b = table.concat(remaining, ";")
            end
            local claims = sentClaims[req.p]
            local send = req.p == "ACMSG_PETLOOT" and AP.SendServerWhisp or AP.SendPrimeMessage
            local body = req.b
            if req.p == "ACMSG_MPLUS_VAULT" then body = "" end
            local sent = HasPrimeTransport() and send(req.p, body)
            if claims and sent then
                for id, prev in pairs(claims) do
                    if now - prev.sentAt >= claimTimeout then claims[id] = nil end
                end
                req.sentAt = now
                claims[req.b] = req
            end
            if not sent and req.p == "ACMSG_ATC_CACHE" then
                for cid in req.b:gmatch("%d+") do creatureRequested[tonumber(cid)] = nil end
            end
            self.wait = claims and claimWait or 0.52
        end
    end)

    local function IsAlreadyQueued(p, bStr, needed)
        local pending = sentClaims[p] and sentClaims[p][bStr]
        if pending and GetTime() - pending.sentAt < claimTimeout then return true end
        for i = 1, #srvReqQueue do
            local q = srvReqQueue[i]
            if q.p == p and q.b == bStr then
                -- An explicit request must survive cancellation of a background job.
                if not needed then q.needed = nil end
                return true
            end
        end
        return false
    end

    function AP:GetPendingClaimCount()
        local n = 0
        for i = 1, #srvReqQueue do
            local p = srvReqQueue[i] and srvReqQueue[i].p
            if p == "ACMSG_ATM_CLAIM" or p == "ACMSG_ATZ_CLAIM" then
                n = n + 1
            end
        end
        return n
    end

    -- Code 4 is an explicit refusal. Retry once within the dispatch interval
    -- of our own batch. Missing replies never cause automatic retries.
    local function HandleClaimReply(prefix, body, code)
        local req = sentClaims[prefix][body]
        sentClaims[prefix][body] = nil
        if code == 0 or code == 3 then
            -- A late success or "already claimed" also cancels a queued retry.
            for i = #srvReqQueue, 1, -1 do
                local q = srvReqQueue[i]
                if q.p == prefix and q.b == body then table.remove(srvReqQueue, i) end
            end
        end
        if code ~= 4 or not req or req.retried or GetTime() - req.sentAt >= claimWait then return false end
        if AP:GetPendingClaimCount() == 0 or AP.IsInCombat() or not HasPrimeTransport() then return false end
        if IsAlreadyQueued(prefix, body) then return false end
        req.retried = true
        table.insert(srvReqQueue, req)
        zoneReqFrame:Show()
        return true
    end

    function AP:ClaimMilestone(id)
        id = tonumber(id)
        if not id or not HasPrimeTransport() then return false end
        if AP.IsInCombat() then return false end
        local bStr = tostring(id)
        if not IsAlreadyQueued("ACMSG_ATM_CLAIM", bStr) then
            table.insert(srvReqQueue, { p = "ACMSG_ATM_CLAIM", b = bStr })
        end
        zoneReqFrame:Show()
        return true
    end

    function AP:ClaimAtzReward(kind, id)
        kind = tonumber(kind)
        id = tonumber(id)
        if not kind or not id or not HasPrimeTransport() then return false end
        if AP.IsInCombat() then return false end
        local bStr = tostring(kind) .. ":" .. tostring(id)
        if not IsAlreadyQueued("ACMSG_ATZ_CLAIM", bStr) then
            table.insert(srvReqQueue, { p = "ACMSG_ATZ_CLAIM", b = bStr })
        end
        zoneReqFrame:Show()
        return true
    end

    function AP:ClaimReward(rec)
        if type(rec) ~= "table" or not rec.id then return false end
        if rec.t == "zn" or rec.t == "zt" then
            return AP:ClaimAtzReward(rec.kind or (rec.t == "zt" and 2 or 1), rec.id)
        elseif rec.t == "tit" then
            return AP:ClaimAtzReward(3, rec.id)
        end
        return AP:ClaimMilestone(rec.id)
    end

    local function RewardRequest(m)
        if m.t == "zn" or m.t == "zt" or m.t == "tit" then
            local kind = m.t == "tit" and 3 or m.kind or (m.t == "zt" and 2 or 1)
            return "ACMSG_ATZ_CLAIM", tostring(kind) .. ":" .. tostring(m.id)
        end
        return "ACMSG_ATM_CLAIM", tostring(m.id)
    end

    function AP:ClaimAllMilestones()
        if not HasPrimeTransport() then return 0 end
        if AP.IsInCombat() then return 0 end
        local queued = 0
        local all = AP:GetAllRewardsList()
        local atz = AP.serverAtz or {}
        local cap = tonumber(atz.cap) or 0
        local left = (cap > 0) and math.max(0, cap - (tonumber(atz.week) or 0)) or 1e9
        -- Reserve the weekly budget even if the player clicks again before
        -- the first result, or picked a later row manually before the batch.
        if cap > 0 then
            for _, m in ipairs(all) do
                if m.state == 1 and m.id and IsAlreadyQueued(RewardRequest(m)) then
                    left = math.max(0, left - (tonumber(m.frost) or 0))
                end
            end
        end
        for _, m in ipairs(all) do
            local f = tonumber(m.frost) or 0
            if m.state == 1 and m.id and f <= left then
                local prefix, body = RewardRequest(m)
                if not IsAlreadyQueued(prefix, body) then
                    table.insert(srvReqQueue, { p = prefix, b = body })
                    left = left - f
                    queued = queued + 1
                end
            end
        end
        if queued > 0 then zoneReqFrame:Show() end
        return queued
    end

    function AP:RequestMilestonesSync(force)
        if not HasPrimeTransport() then return false end
        if AP.IsCombatLocked() then return false end
        local queued = false
        if force or not (AP.serverMilestones and AP.serverMilestones.loaded) then
            queued = AP:QueueServerRequest("ACMSG_ATM_LIST", nil, force and 0 or 15)
        end
        local atz = AP.serverAtz or {}
        local nat = rawget(_G, "AttuneAtz")
        local hasAtz = atz.loaded or (type(nat) == "table" and nat.loaded)
        if force or not hasAtz then
            queued = AP:QueueServerRequest("ACMSG_ATZ_LIST", nil, force and 0 or 60) or queued
        end
        return queued
    end

    function AP:RequestZoneSync(zoneId, force)
        zoneId = tonumber(zoneId)
        if not zoneId or zoneId <= 0 then return false end
        local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneId]) or zoneId
        if not force and (AP.serverZoneItems[topId] or AwaitingAtlas("ACMSG_ATC_ZONE", zoneId)) then return false end
        return AP:QueueServerRequest("ACMSG_ATC_ZONE", zoneId)
    end

    function AP:QueuePriorityZonesSync(zoneIds, force)
        if type(zoneIds) ~= "table" or not HasPrimeTransport() then return 0 end
        local queued = 0
        for _, zid in ipairs(zoneIds) do
            if zid and zid > 0 and AP:RequestZoneSync(zid, force) then
                queued = queued + 1
            end
        end
        return queued
    end

    function AP:RequestItemSources(itemId, force)
        local eid = AP.ExtractItemId(itemId)
        if not eid or not HasPrimeTransport() then return end
        if not force and (AP.serverItemSources[eid] or AwaitingAtlas("ACMSG_ATC_ITEM", eid)) then return end
        if not force then
            local pendingItemReqs = 0
            for i = 1, #srvReqQueue do
                if srvReqQueue[i].p == "ACMSG_ATC_ITEM" then
                    pendingItemReqs = pendingItemReqs + 1
                end
            end
            if pendingItemReqs >= 8 then return end
        end
        return AP:QueueServerRequest("ACMSG_ATC_ITEM", eid)
    end

    function AP:RequestNpcSpawns(cid, force)
        cid = tonumber(cid)
        if not cid or cid <= 0 or not HasPrimeTransport() then return end
        if not force and (AP.serverSpawns[cid] or AwaitingAtlas("ACMSG_ATC_SPAWNS", cid)) then return end
        return AP:QueueServerRequest("ACMSG_ATC_SPAWNS", cid)
    end

    function AP:WarmCreatureCache(idOrList)
        if not HasPrimeTransport() then return end
        local maxIds = (type(SendServerMessage) == "function") and 60 or 25
        local parts = {}
        if type(idOrList) == "table" then
            for _, id in ipairs(idOrList) do
                id = tonumber(id)
                if NeedCreature(id) then
                    creatureRequested[id] = "queued"
                    table.insert(parts, tostring(id))
                    if #parts >= maxIds then break end
                end
            end
        else
            local id = tonumber(idOrList)
            if NeedCreature(id) then
                creatureRequested[id] = "queued"
                table.insert(parts, tostring(id))
            end
        end
        if #parts > 0 then
            table.insert(srvReqQueue, { p = "ACMSG_ATC_CACHE", b = table.concat(parts, ";") })
            zoneReqFrame:Show()
        end
    end

    function AP:QueueServerRequest(p, b, minCooldown, needed)
        if not p or not HasPrimeTransport() then return false end
        local bStr = b ~= nil and tostring(b) or nil
        -- Force bypasses the passive 30 s timeout, but not another
        -- in-flight read for this same Atlas object in the last two seconds.
        local atlas = atlasReadAt[p]
        local sentAt = atlas and atlas[tonumber(bStr)]
        if sentAt and GetTime() - sentAt < 2 then return false end
        local floorSec = IsStateRead(p, bStr) and syncFloor[p]
        if floorSec then
            if bStr == "" then bStr = nil end
            minCooldown = math.max(minCooldown or 0, floorSec)
        end
        if RecentlySent(p, minCooldown, GetTime()) then return false end
        if IsAlreadyQueued(p, bStr, needed) then return false end
        table.insert(srvReqQueue, { p = p, b = bStr, cooldown = minCooldown, needed = needed })
        zoneReqFrame:Show()
        return true
    end

    local function QueueServerReq(p, b, minCooldown)
        return AP:QueueServerRequest(p, b, minCooldown)
    end

    -- Hardmode returns quality and order with AAMASK. Keep separate reads
    -- as fallbacks for partial replies and clients with older protocols.
    local function CancelFilterRead(prefix)
        -- A bundled reply also satisfies another click during the same
        -- refresh window, even if the fallback was never dispatched.
        AP._observeSync(prefix, GetTime())
    end

    function AP:RequestFilterSync(sharedCooldown)
        if not HasPrimeTransport() or AP.IsCombatLocked() then return false end
        local queued = false
        for _, op in ipairs({"ACMSG_ATTUNE_SYNC", "ACMSG_AS_REQ", "ACMSG_AAMASK_REQ",
                "ACMSG_AABOE_REQ", "ACMSG_AAQUAL_REQ", "ACMSG_AAORDER_REQ"}) do
            queued = QueueServerReq(op, nil, op == "ACMSG_ATTUNE_SYNC" and sharedCooldown or nil) or queued
        end
        return queued
    end

    local function HydrateAtlasFromSavedDB()
        local db = rawget(_G, "AttuneAtlasDB")
        if type(db) ~= "table" then return end
        if (not AP.serverZonesLoaded) and type(db.zones) == "table" and #db.zones > 0 then
            local anyZ = false
            for _, z in ipairs(db.zones) do
                if type(z) == "table" then
                    local zid = tonumber(z.id)
                    if zid and zid ~= 999999 and zid ~= 876 then
                        AP.serverZones[zid] = {
                            id = zid,
                            remain = tonumber(z.remain) or 0,
                            total = tonumber(z.total) or 0,
                            name = z.name or "",
                        }
                        anyZ = true
                    end
                end
            end
            if anyZ then AP.serverZonesLoaded = true end
        end
        if (not AP.serverSummary) and type(db.sum) == "table" then
            local rn = (type(GetRealmName) == "function" and GetRealmName()) or ""
            local pn = (type(UnitName) == "function" and UnitName("player")) or ""
            local s = db.sum[rn .. "-" .. pn]
            if type(s) == "table" then
                AP.serverSummary = {
                    doneBase = tonumber(s[1]) or 0,
                    totalBase = tonumber(s[2]) or 0,
                    acc = tonumber(s[3]) or 0,
                    hero = tonumber(s[4]) or 0,
                    v2 = (s[5] == 1),
                }
            end
        end
    end

    function AP:RequestServerSync(force, opts)
        if not HasPrimeTransport() then return false end
        local now = GetTime()
        local isLogin = (type(opts) == "table" and opts.login == true) and not force
        local isUiOpen = (type(opts) == "table" and opts.uiOpen == true) and not force
        local activeTab = (type(opts) == "table" and opts.tab) or nil
        local topOnly = force and activeTab == "top"
        if not force and not isLogin and not isUiOpen and (now - lastSyncTs) < 15 then return false end
        if AP.IsCombatLocked() then return false end
        if force then
            if topOnly then self:RequestRaidInfoSync(3.1) end
            if now >= lastManualSync and now - lastManualSync < (topOnly and 5 or 3.1) then return false end
            if topOnly then
                if now - lastTopSync < 3.1 then return false end
                lastTopSync = now
            else
                lastManualSync = now
            end
        end
        HydrateAtlasFromSavedDB()
        local nativeAtlas = (_G.AttuneAtlasRealmOK == true) or (type(_G.AttuneAtz) == "table")
        if isLogin then
            -- Passive login fallback only: native Custom_Attune / AttuneAtlas already request
            -- FORGE_SYNC (0.12s), ATTUNE_STATS (0s), ATTUNE_SYNC (1.2s) and ATM/ATZ (15s).
            -- Zero duplicate/heavy Atlas queries on /reload; /ap OpenUI fetches live Atlas gently on demand.
            if not AP.forgeMapLoaded then
                QueueServerReq("ACMSG_FORGE_SYNC", nil, 15)
            end
            if (not _G.ATC_StatsLoaded) and (not AP.serverAttuneLoaded) then
                QueueServerReq("ACMSG_ATTUNE_STATS_REQUEST", nil, 15)
            end
            return true
        end
        if isUiOpen then
            -- Gentle, tab-scoped lazy sync on first UI open: never burst 8-10 opcodes at once!
            -- Only queue missing live Atlas summary/zones (paced via srvReqQueue) and skip
            -- duplicate FORGE/STATS/ATM/ATZ/WH/WB requests that aren't needed for the active tab.
            if (now - lastSyncTs) < 15 then return false end
            lastSyncTs = now
            if not AP.serverSummaryLive then
                QueueServerReq("ACMSG_ATC_SUMMARY", nil, 15)
            end
            if not AP.serverZonesLive then
                QueueServerReq("ACMSG_ATC_ZONES", nil, 15)
            end
            if activeTab == "summary" and not nativeAtlas then
                AP:RequestMilestonesSync(false)
            end
            return true
        end
        lastSyncTs = now
        -- A full refresh can follow Talorian's Top window. Keep the extra
        -- reads, but reuse the data both screens requested moments ago.
        local reuseTop = force and not topOnly and now - lastTopSync < 5
        local cd = reuseTop and 5 or (force and 0 or 15)
        if SyncBusy(now) then
            QueueServerReq("ACMSG_ATC_SUMMARY", nil, cd)
        elseif not RecentlySent("ACMSG_ATC_SUMMARY", math.max(cd, syncFloor.ACMSG_ATC_SUMMARY), now)
            and not IsAlreadyQueued("ACMSG_ATC_SUMMARY", nil) then
            AP.SendPrimeMessage("ACMSG_ATC_SUMMARY")
        end
        if force or not AP.serverZonesLive then
            QueueServerReq("ACMSG_ATC_ZONES", nil, cd)
        end
        if not topOnly and (force or not nativeAtlas) then AP:RequestMilestonesSync(force) end
        if force or not AP.forgeMapLoaded then
            QueueServerReq("ACMSG_FORGE_SYNC", nil, cd)
        end
        if not _G.ATC_StatsLoaded or _G.ATC_StatsDirty then
            QueueServerReq("ACMSG_ATTUNE_STATS_REQUEST", nil, cd)
        end
        if force then
            if topOnly then
                QueueServerReq("ACMSG_ATTUNE_SYNC")
            else
                self:RequestFilterSync(cd)
            end
            if not topOnly or (_G.GuildBankFrame and _G.GuildBankFrame:IsShown()) then
                QueueServerReq("ACMSG_FORGE_GSYNC")
            end
            RequestCompletedQuests()
            if type(SendAddonMessage) == "function" then
                local me = UnitName and UnitName("player")
                if me and me ~= "" then
                    AP:RequestPetLootState(cd)
                end
            end
        end
        return true, reuseTop
    end

    local function SendPetLootCmd(cmd)
        if not cmd then return false end
        return AP.SendServerWhisp("ACMSG_PETLOOT", tostring(cmd))
    end

    function AP:CanPetLootSplit()
        local s = AP.petLootState or {}
        return (s.proto or 0) >= 7 and (s.dspHas or 0) == 1
    end

    function AP:CanPetLootJunk()
        local s = AP.petLootState or {}
        return (s.proto or 0) >= 10 and (s.dspHas or 0) == 1
    end

    function AP:RequestPetLootState(sharedCooldown)
        return AP:QueueServerRequest("ACMSG_PETLOOT", "state", sharedCooldown)
    end

    function AP:TakePetLootItem(dbId, count)
        dbId = tonumber(dbId)
        if not dbId then return false end
        if count and tonumber(count) and tonumber(count) > 1 then
            return SendPetLootCmd("take:" .. dbId .. ":" .. tonumber(count))
        end
        return SendPetLootCmd("take:" .. dbId)
    end

    function AP:SplitPetLootItem(dbId)
        dbId = tonumber(dbId)
        if not dbId or not AP:CanPetLootSplit() then return false end
        return SendPetLootCmd("split:" .. dbId)
    end

    function AP:ScanPetLootJunk(cat)
        if not AP:CanPetLootJunk() then
            AP.Chat("|cffffd200[AttuneParser]|r Массовое расщепление хлама доступно с профессией 'Расщепление эссенций' (навык 10; откройте Сборщик хотя бы раз).")
            return false
        end
        AP.petLootJunk = AP.petLootJunk or {}
        local j = AP.petLootJunk
        local id = tonumber(cat) or 0
        local body = "junkscan:" .. tostring(id)
        if self:RecentCommand("ACMSG_PETLOOT", body, 0.6) then return false end
        if not SendPetLootCmd(body) then return false end
        j.askPending, j.askCategory, j.askUntil = true, id, GetTime() + 8
        return true
    end

    function AP:RunPetLootJunk(cat)
        if not AP:CanPetLootJunk() then return false end
        return SendPetLootCmd("junkgo:" .. tostring(tonumber(cat) or 0))
    end

    function AP:StopPetLootJunk()
        return SendPetLootCmd("junkstop")
    end

    function AP:SetAutoAbsorb(on)
        if not HasPrimeTransport() then return false end
        if not self:SendSetting(on and "ACMSG_AUTOABSORB_ON" or "ACMSG_AUTOABSORB_OFF") then return false end
        AP.autoSwap.on = on and true or false
        AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
        return true
    end

    function AP:SetAutoAbsorbBoE(allow)
        if not HasPrimeTransport() then return false end
        if not self:SendSetting("ACMSG_AABOE_SET", allow and "1" or "0") then return false end
        AP.autoSwap.boeAllowed = allow and true or false
        AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
        return true
    end

    function AP:SetAutoAbsorbOrder(worst)
        if not HasPrimeTransport() then return false end
        if not self:SendSetting("ACMSG_AAORDER_SET", worst and "1" or "0") then return false end
        AP.autoSwap.orderWorst = worst and true or false
        AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
        return true
    end

    function AP:SetAutoSellActive(on)
        if not HasPrimeTransport() or not (AP.autoSwap and AP.autoSwap.unlocked) then return false end
        if not self:SendSetting("ACMSG_AS_ACTIVE_SET", on and "1" or "0") then return false end
        AP.autoSwap.active = on and true or false
        AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
        return true
    end

    function AP:SweepAbsorbedNow(confirmManual)
        if not HasPrimeTransport() then return false end
        if not (AP.autoSwap and AP.autoSwap.unlocked) then
            AP.Chat("|cffffd200[AttuneParser]|r Автопродажа поглощенных не разблокирована на аккаунте.")
            return false
        end
        return AP.SendPrimeMessage("ACMSG_AS_SWEEP", confirmManual and "1" or "0")
    end

    function AP:ToggleItemBlacklist(itemId, tier)
        local eid = AP.ExtractItemId(itemId)
        tier = tonumber(tier) or 0
        if not eid or not HasPrimeTransport() then return false end
        if not (AP.autoSwap and AP.autoSwap.unlocked) then
            AP.Chat("|cffffd200[AttuneParser]|r Черный список доступен после разблокировки автопродажи.")
            return false
        end
        local op = AP:IsItemBlacklisted(eid, tier) and "ACMSG_AS_BL_DEL" or "ACMSG_AS_BL_ADD"
        return AP.SendPrimeMessage(op, eid .. " " .. tier)
    end

    function AP:SyncGuildBankForge()
        return AP:QueueServerRequest("ACMSG_FORGE_GSYNC")
    end

    function AP:ExchangeBagum(dir, kind, qty)
        if not HasPrimeTransport() then return false end
        if not (AP.bagum and AP.bagum.open) then return false end
        dir = tonumber(dir) or 0
        kind = tonumber(kind) or 0
        qty = math.max(1, tonumber(qty) or 1)
        if not AP.SendPrimeMessage("ACMSG_BAGUM_EXCHANGE", string.format("%d %d %d", dir, kind, qty)) then return false end
        -- The server sends a fresh snapshot with the exchange. A different
        -- table means that snapshot (or a new NPC session) already arrived.
        local before, serial = AP.bagum, AP:GetReadSerial("ACMSG_BAGUM_OPEN")
        AP.After(0.8, function()
            if AP.bagum == before and before.open and HasPrimeTransport()
                and serial == AP:GetReadSerial("ACMSG_BAGUM_OPEN") then
                AP.SendPrimeMessage("ACMSG_BAGUM_OPEN", "")
            end
        end, "ap_bagum_ref")
        return true
    end

    local function BuildPetLootJunkText(v)
        local n = v[2] or 0
        local parts = {}
        if (v[3] or 0) > 0 then table.insert(parts, "уже поглощено - " .. v[3]) end
        if (v[4] or 0) > 0 then table.insert(parts, "не на ваш класс - " .. v[4]) end
        if (v[5] or 0) > 0 then table.insert(parts, "нельзя поглотить - " .. v[5]) end
        local t = "Расщепить ненужное в хранилище сборщика?\n\nБудет расщеплено: |cffffffff" .. n .. "|r предм."
        if #parts > 0 then t = t .. "\n(" .. table.concat(parts, ", ") .. ")." end
        if n > 250 then t = t .. "\nЗа один запуск максимум 250 шт." end
        local skip = {}
        if (v[7] or 0) > 0 then table.insert(skip, "нужное/эпик - " .. v[7]) end
        if (v[6] or 0) > 0 then table.insert(skip, "мало навыка - " .. v[6]) end
        if #skip > 0 then t = t .. "\n\nНе тронет: " .. table.concat(skip, "; ") .. "." end
        return t .. "\n\nПредметы пропадут безвозвратно, взамен - эссенции."
    end

    local function FlushDebouncedZone(topId, rawZid)
        AP:Fire("ZONE_UPDATED", topId, rawZid)
    end

    local function ParseColonNums(msg)
        local v, n = {}, 0
        for x in (msg .. ":"):gmatch("([^:]*):") do
            n = n + 1
            v[n] = tonumber(x) or 0
        end
        return v, n
    end

    local function SetParagonState(lvl, curXP, maxXP, extra)
        AP.paragon = {
            level = lvl, curXP = curXP, maxXP = maxXP, loaded = true,
            isParagonHT = extra and extra.isParagonHT or false,
            maxLvl = extra and extra.maxLvl,
            bonusPct = extra and extra.bonusPct,
        }
        AP:Fire("PARAGON_UPDATED", AP.paragon)
    end

    local function HandleAttuneRefresh(msg, prefix)
        if prefix == "ASMSG_ATTUNE_STATS" then DropQueuedRead("ACMSG_ATTUNE_STATS_REQUEST") end
        AP.serverAttuneLoaded = true
        AP:InvalidateCaches(true)
        AP:Fire("ATTUNE_UPDATED", prefix)
        if prefix == "ASMSG_ATTUNE_GAINED" and HasPrimeTransport() then
            AP.After(3.0, function()
                if not AP.IsInCombat() then
                    AP:QueueServerRequest("ACMSG_ATM_LIST")
                    AP:QueueServerRequest("ACMSG_ATZ_LIST", nil, 60)
                end
            end, "ap_rew_after_gain")
        end
    end

    local ADDON_MSG_HANDLERS = {}

    ADDON_MSG_HANDLERS.ASMSG_ATTUNE_TIERS = function(msg, prefix)
        local changed = false
        for _, rec in ipairs({ strsplit(";", msg) }) do
            local t, p = strsplit(":", rec)
            t, p = tonumber(t), tonumber(p)
            if t and p and t >= 0 and t <= 3 then
                if AP.TIER_PCT[t] ~= p or AP.TIER_SOURCE ~= "server" then changed = true end
                AP.TIER_PCT[t] = p
                AP.TIER_SOURCE = "server"
            end
        end
        if not changed then return end
        AP:InvalidateCaches(true)
        AP:Fire("ATTUNE_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_ATTUNE_STATS = HandleAttuneRefresh
    ADDON_MSG_HANDLERS.ASMSG_ATTUNE_GAINED = HandleAttuneRefresh
    ADDON_MSG_HANDLERS.ASMSG_ATTUNE_LIST = HandleAttuneRefresh

    ADDON_MSG_HANDLERS.ASMSG_FORGE_MAP = function(msg, prefix)
        DropQueuedRead("ACMSG_FORGE_SYNC")
        AP.forgeEquip, AP.forgeEquipEid, AP.forgeBag, AP.forgeBagEid, AP.forgeByEntry = {}, {}, {}, {}, {}
        AP.forgeEquipSuffix, AP.forgeBagSuffix = {}, {}
        AP.forgeMapLoaded = true
        for _, rec in ipairs({ strsplit(";", msg) }) do
            if rec ~= "" then
                local a, b, c, d = strsplit(":", rec)
                if a == "E" then
                    local slot, tier = tonumber(b), tonumber(c)
                    if slot and tier then
                        AP.forgeEquip[slot] = tier
                        local lk
                        if slot >= 39 and slot <= 66 then
                            local bSlot = slot - 38
                            AP.forgeBag[-1] = AP.forgeBag[-1] or {}
                            AP.forgeBag[-1][bSlot] = tier
                            lk = GetContainerItemLink and GetContainerItemLink(-1, bSlot)
                        else
                            lk = GetInventoryItemLink and GetInventoryItemLink("player", slot)
                        end
                        local eid = lk and AP.ExtractItemId(lk)
                        if eid then
                            AP.forgeByEntry[eid] = tier
                            if slot >= 39 and slot <= 66 then
                                local bSlot = slot - 38
                                AP.forgeBagEid[-1] = AP.forgeBagEid[-1] or {}
                                AP.forgeBagEid[-1][bSlot] = eid
                            else
                                AP.forgeEquipEid[slot] = eid
                                AP.forgeEquipSuffix[slot] = AP.ExtractSuffix(lk)
                            end
                        end
                    end
                elseif a == "B" then
                    local bg, slot, tier = tonumber(b), tonumber(c), tonumber(d)
                    if bg and slot and tier then
                        AP.forgeBag[bg] = AP.forgeBag[bg] or {}
                        AP.forgeBag[bg][slot] = tier
                        local lk = GetContainerItemLink and GetContainerItemLink(bg, slot)
                        local eid = lk and AP.ExtractItemId(lk)
                        if eid then
                            AP.forgeByEntry[eid] = tier
                            AP.forgeBagEid[bg] = AP.forgeBagEid[bg] or {}
                            AP.forgeBagEid[bg][slot] = eid
                            AP.forgeBagSuffix[bg] = AP.forgeBagSuffix[bg] or {}
                            AP.forgeBagSuffix[bg][slot] = AP.ExtractSuffix(lk)
                        end
                    end
                end
            end
        end
        AP:InvalidateItemStatus()
        AP:InvalidateZoneCache(nil)
        AP:Fire("FORGE_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_FORGE_GMAP = function(msg, prefix)
        local clearFlag, payload = strsplit("\t", msg, 2)
        if clearFlag ~= "1" and clearFlag ~= "0" then
            payload, clearFlag = msg, "1"
        end
        if clearFlag == "1" then
            DropQueuedRead("ACMSG_FORGE_GSYNC")
            AP.forgeGuild = {}
        end
        if payload and payload ~= "" then
            for _, rec in ipairs({ strsplit(";", payload) }) do
                local a, tab, slot, tier = strsplit(":", rec)
                if a == "G" then
                    tab, slot, tier = tonumber(tab), tonumber(slot), tonumber(tier)
                    if tab and slot and tier then
                        AP.forgeGuild[tab] = AP.forgeGuild[tab] or {}
                        AP.forgeGuild[tab][slot] = tier
                    end
                end
            end
        end
        AP:InvalidateItemStatus()
        AP:InvalidateZoneCache(nil)
        AP:Fire("FORGE_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_FORGE_NEW = function(msg, prefix)
        local tier, entry = strsplit("|", msg)
        tier, entry = tonumber(tier), tonumber(entry)
        if entry and tier then
            AP.forgeByEntry[entry] = tier
            AP:InvalidateItemStatus(entry)
            AP:InvalidateZoneCache(nil)
            AP:Fire("FORGE_UPDATED", prefix, entry, tier)
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_AUCTION_FORGE = function(msg)
        AP.auctionForge = {}
        for rec in msg:gmatch("[^;]+") do
            local e, bo, c, t = rec:match("(%d+):(%d+):(%d+):(%d+)")
            if e then AP.auctionForge[e .. ":" .. bo .. ":" .. c] = tonumber(t) end
        end
        AP:Fire("AUCTION_FORGE_UPDATED")
    end

    ADDON_MSG_HANDLERS.ASMSG_ATM_LIST = function(msg)
        local cnt, first, payload = strsplit("\t", msg, 3)
        if first == "1" then DropQueuedRead("ACMSG_ATM_LIST") end
        if first == "1" or not milestoneTmp then milestoneTmp = {} end
        if payload and payload ~= "" then
            for rec in payload:gmatch("[^;]+") do
                local id, need, st, el, ep, lg, ti, t2 = strsplit(":", rec)
                id = tonumber(id)
                if id then
                    table.insert(milestoneTmp, {
                        id = id, need = tonumber(need) or 0, state = tonumber(st) or 0,
                        elixir = tonumber(el) or 0, epic = tonumber(ep) or 0,
                        leg = tonumber(lg) or 0, tit = tonumber(ti) or 0, tier2 = (t2 == "1"),
                    })
                end
            end
        end
        local claimable = 0
        for _, m in ipairs(milestoneTmp) do
            if m.state == 1 then claimable = claimable + 1 end
        end
        local accNum = tonumber(cnt) or 0
        AP.serverMilestones = {
            loaded = true, count = accNum > 0 and accNum or #milestoneTmp,
            accCount = accNum,
            list = milestoneTmp, claimable = claimable,
        }
        AP:Fire("MILESTONES_UPDATED", AP.serverMilestones)
    end

    ADDON_MSG_HANDLERS.ASMSG_ATM_RESULT = function(msg)
        local code, id, mail = strsplit("\t", msg)
        local cNum, idNum = tonumber(code), tonumber(id)
        if idNum and HandleClaimReply("ACMSG_ATM_CLAIM", tostring(idNum), cNum) then return end
        if cNum == 0 and idNum then
            local needVal, claimable = nil, 0
            for _, m in ipairs(AP.serverMilestones.list or {}) do
                if m.id == idNum then m.state = 2; needVal = m.need end
                if m.state == 1 then claimable = claimable + 1 end
            end
            AP.serverMilestones.claimable = claimable
            AP:Fire("MILESTONES_UPDATED", AP.serverMilestones)
            AP.Chat("|cff40ff40[AttuneParser]|r Награда за веху (" .. tostring(needVal or idNum) .. " предм.) получена!" .. (mail == "mail" and " Остаток отправлен на почту." or ""))
        elseif cNum == 4 and idNum then
            AP.Chat("|cffff8040[AttuneParser]|r Веха: слишком частый запрос, попробуйте через секунду.")
        elseif cNum and cNum > 0 then
            local errMap = { [1] = "такой вехи нет", [2] = "недостаточно поглощенных вещей", [3] = "награда уже получена", [4] = "слишком частый запрос", [5] = "веха пройдена до запуска наград" }
            AP.Chat("|cffff8040[AttuneParser]|r Веха: " .. (errMap[cNum] or ("ошибка #" .. cNum)))
        end
    end

    -- ATREW_1129: Zone closure rewards (normal + Titanic) and Titanic milestones
    ADDON_MSG_HANDLERS.ASMSG_ATZ_HEAD = function(msg)
        local on, wk, cap, tc = strsplit("\t", msg or "")
        local atz = AP.serverAtz
        atz.on = (on == "1")
        atz.week = tonumber(wk) or 0
        atz.cap = tonumber(cap) or 0
        atz.titan = tonumber(tc) or 0
        if not atz.on then
            atz.tit = {}
            atz.byId = {}
        end
        AP:Fire("MILESTONES_UPDATED", AP.serverMilestones)
    end

    ADDON_MSG_HANDLERS.ASMSG_ATZ_TIT = function(msg)
        local first, payload = strsplit("\t", msg or "", 2)
        if first == "1" or not atzTitTmp then atzTitTmp = {} end
        if payload and payload ~= "" then
            for rec in payload:gmatch("[^;]+") do
                local id, need, st, el, ep, lg, ti, t2 = strsplit(":", rec)
                id = tonumber(id)
                if id then
                    table.insert(atzTitTmp, {
                        t = "tit", key = "t" .. tostring(id), id = id,
                        need = tonumber(need) or 0, state = tonumber(st) or 0,
                        elixir = tonumber(el) or 0, epic = tonumber(ep) or 0,
                        leg = tonumber(lg) or 0, tit = tonumber(ti) or 0,
                        tier2 = (t2 == "1"),
                    })
                end
            end
        end
        AP.serverAtz.tit = AP.serverAtz.on and atzTitTmp or {}
        AP:Fire("MILESTONES_UPDATED", AP.serverMilestones)
    end

    ADDON_MSG_HANDLERS.ASMSG_ATZ_LIST = function(msg)
        local first, payload = strsplit("\t", msg or "", 2)
        if first == "1" then DropQueuedRead("ACMSG_ATZ_LIST") end
        if first == "1" or not atzListTmp then atzListTmp = {} end
        if payload and payload ~= "" then
            for rec in payload:gmatch("[^;]+") do
                local id, tot, rem, remT, cat, fN, fT, eN, cQ, sN, sT = strsplit(":", rec)
                id = tonumber(id)
                if id then
                    atzListTmp[id] = {
                        id = id, total = tonumber(tot) or 0,
                        rem = tonumber(rem) or 0, remT = tonumber(remT) or 0,
                        cat = tonumber(cat) or 6, frostN = tonumber(fN) or 0,
                        frostT = tonumber(fT) or 0, elixN = tonumber(eN) or 0,
                        chestQ = tonumber(cQ) or 1, stN = tonumber(sN) or 0,
                        stT = tonumber(sT) or 0,
                    }
                end
            end
        end
        AP.serverAtz.byId = AP.serverAtz.on and atzListTmp or {}
        AP.serverAtz.loaded = true
        AP:Fire("MILESTONES_UPDATED", AP.serverMilestones)
    end

    ADDON_MSG_HANDLERS.ASMSG_ATZ_RESULT = function(msg)
        local code, kind, id, frost, mail = strsplit("\t", msg or "")
        local cNum, kNum, idNum = tonumber(code), tonumber(kind) or 0, tonumber(id) or 0
        if HandleClaimReply("ACMSG_ATZ_CLAIM", kNum .. ":" .. idNum, cNum) then return end
        local fNum = tonumber(frost) or 0
        if cNum == 0 and idNum > 0 then
            local atz = AP.serverAtz
            local what = ""
            if kNum == 3 then
                local needVal = idNum
                for _, m in ipairs(atz.tit or {}) do
                    if m.id == idNum then m.state = 2; needVal = m.need end
                end
                what = "веху в титане (" .. tostring(needVal) .. " предм.)"
            elseif kNum == 1 or kNum == 2 then
                local z = atz.byId and atz.byId[idNum]
                if z then
                    if kNum == 1 then
                        z.stN = 2
                        if fNum <= 0 then fNum = z.frostN or 0 end
                    else
                        z.stT = 2
                        if fNum <= 0 then fNum = z.frostT or 0 end
                    end
                end
                if fNum > 0 then
                    atz.week = (tonumber(atz.week) or 0) + fNum
                end
                local zName = AP.ResolveAtzZoneName(idNum)
                what = (kNum == 2 and "закрытие в титане: " or "закрытый раздел: ") .. zName
            else
                what = "награду #" .. tostring(idNum)
            end
            AP:Fire("MILESTONES_UPDATED", AP.serverMilestones)
            AP.Chat("|cff40ff40[AttuneParser]|r Награда за " .. what .. " получена!" .. (mail == "mail" and " Остаток отправлен на почту." or ""))
        elseif cNum == 4 and kNum > 0 and idNum > 0 then
            AP.Chat("|cffff8040[AttuneParser]|r Награда раздела: слишком частый запрос, попробуйте через секунду.")
        elseif cNum and cNum > 0 then
            local errMap = {
                [1] = "такого раздела нет",
                [2] = "раздел еще не закрыт",
                [3] = "награда уже получена",
                [4] = "слишком частый запрос",
                [6] = "достигнут недельный лимит Эмблем льда за разделы - остальное можно забрать с понедельника",
                [7] = "награды за разделы сейчас выключены",
            }
            AP.Chat("|cffff8040[AttuneParser]|r Награда раздела: " .. (errMap[cNum] or ("ошибка #" .. cNum)))
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_ATC_SUMMARY = function(msg, prefix)
        local a, c, d, e, v = strsplit(":", msg)
        if tonumber(a) and tonumber(c) then DropQueuedRead("ACMSG_ATC_SUMMARY") end
        AP.serverSummary = {
            doneBase = tonumber(a) or 0, totalBase = tonumber(c) or 0,
            acc = tonumber(d) or 0, hero = tonumber(e) or 0, v2 = (v == "2"),
        }
        AP.serverSummaryLive = true
        AP:Fire("ATTUNE_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_ATC_ZONES = function(msg, prefix)
        AP.serverZonesLoaded = true
        AP.serverZonesLive = true
        local clear, payload = strsplit("\t", msg, 2)
        if clear == "1" then
            DropQueuedRead("ACMSG_ATC_ZONES")
            AP.serverZones = {}
            AP.serverAllZones = nil
        end
        if payload and payload ~= "" then
            for rec in payload:gmatch("([^;]+)") do
                local id, rem, tot, nm = strsplit(":", rec, 4)
                local zid = tonumber(id)
                if zid == 999999 then
                    -- ATZALL_1114 summary pseudo-zone ("All zones"): keep separate so it never pollutes per-zone tables
                    AP.serverAllZones = { id = 999999, remain = tonumber(rem) or 0, total = tonumber(tot) or 0, name = nm or "" }
                elseif zid and zid ~= 876 then
                    AP.serverZones[zid] = { id = zid, remain = tonumber(rem) or 0, total = tonumber(tot) or 0, name = nm or "" }
                end
            end
        end
        AP:InvalidateZoneCache(nil)
        AP:Fire("ATTUNE_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_ATC_ZONE = function(msg)
        local zidStr, clear, payload = strsplit("\t", msg, 3)
        local rawZid = tonumber(zidStr)
        if not rawZid or rawZid == 999999 or rawZid == 876 then return end
        if clear == "1" then DropQueuedRead("ACMSG_ATC_ZONE", tostring(rawZid)) end
        local topMap = AP.Data and AP.Data.TopMap or {}
        local topId = topMap[rawZid] or rawZid
        if clear == "1" then
            AP.serverZoneItems[topId] = {}
            if AP.serverZoneItemsSfx then AP.serverZoneItemsSfx[topId] = nil end
        elseif not AP.serverZoneItems[topId] then
            AP.serverZoneItems[topId] = {}
        end
        local changedStatus = false
        local bucket = AP.serverZoneItems[topId]
        if payload and payload ~= "" then
            local parsedRecs, packetIsFmt2, packetIsFmt1 = {}, false, false
            for rec in payload:gmatch("([^;]+)") do
                local f1, f2, f3, f4, f5, f6, f7 = rec:match("^(%d+):(%-?%d+):(%d+):(%d+):(%d+):(%d+):(%d+)")
                if f1 then
                    local n2, n3, n4, n5 = tonumber(f2) or 0, tonumber(f3) or 0, tonumber(f4) or 0, tonumber(f5) or 0
                    -- Format 2: e:sfx:q:sl:st:md:pc | Format 1: e:q:sl:st:ab:md:pc
                    if n2 <= 0 or n2 > 7 or n5 > 1 or n4 > 8 then
                        if n3 <= 7 then packetIsFmt2 = true end
                    elseif n3 > 7 then
                        packetIsFmt1 = true
                    end
                    parsedRecs[#parsedRecs + 1] = { f1, n2, f3, f4, f5, f6, f7, n3, n4, n5 }
                end
            end
            for _, r in ipairs(parsedRecs) do
                local useFmt2 = packetIsFmt2
                if not packetIsFmt2 and not packetIsFmt1 then
                    useFmt2 = (r[2] <= 0 or r[2] > 7 or r[10] > 1 or r[9] > 8)
                end
                local e, sfx, q, sl, st, ab, md, pc
                if useFmt2 then
                    e, sfx, q, sl, st, md, pc = r[1], r[2], r[3], r[4], r[5], r[6], r[7]
                    ab = ((tonumber(r[7]) or 0) >= 100) and "1" or "0"
                else
                    e, sfx, q, sl, st, ab, md, pc = r[1], 0, r[2], r[3], r[4], r[5], r[6], r[7]
                end
                local eid = tonumber(e)
                if eid and eid > 0 then
                    local isAbsItem = (tonumber(ab) == 1) or ((tonumber(pc) or 0) >= 100)
                    local prevRec = bucket[eid]
                    local qNum, slNum, stNum, mdNum, pcNum = tonumber(q) or 0, tonumber(sl) or 0, tonumber(st) or 1, tonumber(md) or 0, tonumber(pc) or 0
                    if sfx ~= 0 then
                        AP.serverZoneItemsSfx = AP.serverZoneItemsSfx or {}
                        AP.serverZoneItemsSfx[topId] = AP.serverZoneItemsSfx[topId] or {}
                        AP.serverZoneItemsSfx[topId][eid .. ":" .. sfx] = {
                            itemId = eid, quality = qNum, slot = slNum, srcType = stNum,
                            absorbed = isAbsItem, modeMask = mdNum, pct = pcNum, suffix = sfx,
                        }
                    end
                    if (not prevRec) or sfx == 0 or (prevRec.suffix or 0) == sfx or ((prevRec.suffix or 0) ~= 0 and prevRec.absorbed and not isAbsItem) then
                        bucket[eid] = {
                            quality = qNum, slot = slNum, srcType = stNum,
                            absorbed = isAbsItem, modeMask = mdNum, pct = pcNum, suffix = sfx,
                        }
                    end
                    if isAbsItem and sfx == 0 and not AP.serverAbsorbedItems[eid] then
                        AP.serverAbsorbedItems[eid] = true
                        AP._mem.statusCache()[eid] = nil
                        changedStatus = true
                    end
                end
            end
        end
        if changedStatus then AP._ownedEpoch = (AP._ownedEpoch or 1) + 1 end
        AP:InvalidateZoneCache(topId)
        AP.After(0.08, function() FlushDebouncedZone(topId, rawZid) end, "ap_zone_upd_" .. topId)
    end

    -- Atlas continuations can be replayed. Index the existing rows only for
    -- the duration of a merge, preserving first-seen order and the wire format.
    local function mergeAtlasRows(rows, clear, payload, parse, key)
        local reset = clear == "1" or not rows
        if reset then rows = {} end
        local seen, changed = {}, reset
        for _, row in ipairs(rows) do seen[key(row)] = true end
        for rec in (payload or ""):gmatch("[^;]+") do
            local row = parse(rec)
            local id = key(row)
            if not seen[id] then
                seen[id], changed = true, true
                rows[#rows + 1] = row
            end
        end
        return rows, changed
    end

    local function parseSource(rec)
        local st, smp, z, mp, cnt, zn, sn, disp, ch, sp, sx, sy = strsplit(":", rec, 12)
        return {
            st = tonumber(st) or 0, smp = tonumber(smp) or 0, z = tonumber(z) or 0,
            mp = tonumber(mp) or 0, cnt = tonumber(cnt) or 0, zn = zn or "", sn = sn or "",
            disp = tonumber(disp) or 0, chance = tonumber(ch) or 0, spawns = tonumber(sp) or 0,
            sx = tonumber(sx) or 0, sy = tonumber(sy) or 0,
        }
    end

    local function sourceKey(r)
        return table.concat({ r.st, r.smp, r.z, r.mp, r.cnt, r.zn, r.sn, r.disp, r.chance, r.spawns, r.sx, r.sy }, ":")
    end

    local function parseSpawn(rec)
        local mp, z, x, y = strsplit(":", rec, 4)
        return { map = tonumber(mp) or 0, zone = tonumber(z) or 0, x = tonumber(x) or 0, y = tonumber(y) or 0 }
    end

    local function spawnKey(r)
        return table.concat({ r.map, r.zone, r.x, r.y }, ":")
    end

    ADDON_MSG_HANDLERS.ASMSG_ATC_ITEM = function(msg)
        local id, clear, payload = strsplit("\t", msg, 3)
        local eid = tonumber(id)
        if not eid or eid <= 0 then return end
        if clear == "1" then DropQueuedRead("ACMSG_ATC_ITEM", tostring(eid)) end
        local rows, changed = mergeAtlasRows(AP.serverItemSources[eid], clear, payload, parseSource, sourceKey)
        if not changed then return end
        AP.serverItemSources[eid] = rows
        AP._mem.sourceCache[eid] = nil
        AP._mem.heavyQuestCache()[eid] = nil
        AP._sourceEpoch = (AP._sourceEpoch or 0) + 1
        AP:Fire("ITEM_SOURCES_UPDATED", eid)
    end

    ADDON_MSG_HANDLERS.ASMSG_ATC_SPAWNS = function(msg)
        local id, clear, payload = strsplit("\t", msg, 3)
        local cid = tonumber(id)
        if not cid or cid <= 0 then return end
        if clear == "1" then DropQueuedRead("ACMSG_ATC_SPAWNS", tostring(cid)) end
        local rows, changed = mergeAtlasRows(AP.serverSpawns[cid], clear, payload, parseSpawn, spawnKey)
        if not changed then return end
        AP.serverSpawns[cid] = rows
        AP:Fire("SPAWNS_UPDATED", cid)
    end

    ADDON_MSG_HANDLERS.ASMSG_XITEM = function(msg)
        local v = { strsplit("\t", msg) }
        local eid = tonumber(v[1])
        if eid then
            AP.xItemCache[eid] = {
                tonumber(v[2]) or 0, tonumber(v[3]) or 0,
                tonumber(v[4]) or 0, tonumber(v[5]) or 0, tonumber(v[6]) or 0,
            }
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_PETLOOT_STATE = function(msg, prefix)
        local v, n = ParseColonNums(msg)
        if n < 15 then return end
        DropQueuedRead("ACMSG_PETLOOT", "state")
        local prevSt = AP.petLootState
        local rev, cnt = v[21] or 0, v[9] or 0
        local pTier = math.max(0, math.min(5, v[7] or 0))
        local pCap = (v[10] and v[10] > 0) and v[10] or (AP.PETLOOT_CAPS and AP.PETLOOT_CAPS[pTier]) or 100
        local sameRev = (prevSt and prevSt.rev == rev)
        if (not sameRev) or cnt == 0 then AP.petLootItems = {} end
        AP.petLootState = {
            balance = v[1] or 0, vendor = v[6] or 0, rev = rev, count = cnt, total = cnt,
            tier = pTier, cap = pCap, proto = v[20] or 0, sellMask = v[22] or 7, flags = v[23] or 0,
            dspHas = v[28] or 0, dspSkill = v[29] or 0,
            page = sameRev and prevSt.page or nil, pages = sameRev and prevSt.pages or nil, loaded = true,
        }
        AP:Fire("PETLOOT_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_PETLOOT_ITEMS = function(msg, prefix)
        local v, n = ParseColonNums(msg)
        if n < 3 then return end
        AP.petLootState.page = v[1]
        AP.petLootState.pages = math.max(1, v[2])
        AP.petLootState.total = v[3]
        if v[3] == 0 then AP.petLootItems = {} end
        AP:Fire("PETLOOT_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_PETLOOT_ITEM = function(msg)
        local v, n = ParseColonNums(msg)
        local dbId, itemId = v[2], v[3]
        if n < 3 or dbId <= 0 or itemId <= 0 then return end
        AP.petLootItems[dbId] = {
            dbId = dbId, itemId = itemId, count = (v[4] and v[4] > 0) and v[4] or 1,
            forgeTier = v[5] or 0, absBP = v[6] or 0, done = v[7] or 0, sfx = v[8] or 0, dspReq = v[9] or 0,
        }
        AP.After(0.08, function() AP:Fire("PETLOOT_UPDATED", "ASMSG_PETLOOT_ITEM") end, "ap_petloot_upd")
    end

    ADDON_MSG_HANDLERS.ASMSG_DSP_RES = function(msg, prefix)
        local f = { strsplit("\t", msg) }
        local sk = tonumber(f[7])
        if sk and AP.petLootState then
            AP.petLootState.dspSkill = sk
            AP:Fire("PETLOOT_UPDATED", prefix)
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_PETLOOT_JUNK = function(msg)
        local v = ParseColonNums(msg)
        local wasRun = AP.petLootJunk and AP.petLootJunk.running ~= nil
        local busy = v[10] == 1
        AP.petLootJunk = AP.petLootJunk or {}
        AP.petLootJunk.summary = v
        AP.petLootJunk.running = busy and (AP.petLootJunk.running or { 0, math.min(v[2] or 0, 250) }) or nil
        local j = AP.petLootJunk
        local expired = j.askUntil and GetTime() > j.askUntil
        local ask = j.askPending and not expired and (not j.askCategory or j.askCategory == v[1])
        if ask or expired then j.askPending, j.askCategory, j.askUntil = false, nil, nil end
        if ask and not busy then
            if v[9] ~= 1 then
                AP.Chat("|cffffd200[AttuneParser]|r Сборщик еще проверяет поглощение. Попробуйте через пару секунд.")
            elseif (v[2] or 0) == 0 then
                AP.Print("В хранилище сборщика нет ненужных вещей для расщепления.")
            elseif StaticPopupDialogs and StaticPopup_Show then
                StaticPopupDialogs["ATTUNEPARSER_PETLOOT_JUNK"] = {
                    text = BuildPetLootJunkText(v), button1 = YES or "Да", button2 = NO or "Нет",
                    timeout = 0, whileDead = 1, hideOnEscape = 1,
                    OnAccept = function() AP:RunPetLootJunk(v[1] or 0) end,
                }
                StaticPopup_Show("ATTUNEPARSER_PETLOOT_JUNK")
            end
        elseif wasRun and not busy then
            AP.Chat(string.format("|cff40ff40[AttuneParser]|r Расщепление ненужного завершено. Осталось подходящего: %d.", v[2] or 0))
        end
        AP:Fire("PETLOOT_JUNK_UPDATED", v)
    end

    ADDON_MSG_HANDLERS.ASMSG_DSP_PROG = function(msg)
        local tag, done, asked = msg:match("^([^\t]*)\t(%d+)\t(%d+)")
        if tag == "junk" then
            AP.petLootJunk = AP.petLootJunk or {}
            AP.petLootJunk.running = { tonumber(done) or 0, tonumber(asked) or 0 }
            AP:Fire("PETLOOT_JUNK_UPDATED", AP.petLootJunk.running)
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_AUTOABSORB = function(msg, prefix)
        AP.autoSwap.on = (tonumber(msg:match("(%-?%d+)")) == 1)
        AP:Fire("AUTOSWAP_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_AAMASK = function(msg, prefix)
        local m = tonumber(msg:match("(%d+)"))
        if m then AP.autoSwap.groupMask = m; AP:Fire("AUTOSWAP_UPDATED", prefix) end
    end

    ADDON_MSG_HANDLERS.ASMSG_AAQUAL = function(msg, prefix)
        local q = tonumber(msg:match("(%d+)"))
        if q then
            CancelFilterRead("ACMSG_AAQUAL_REQ")
            AP.autoSwap.qualMask = q
            AP:Fire("AUTOSWAP_UPDATED", prefix)
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_AAORDER = function(msg, prefix)
        local oo = tonumber(msg:match("(%d+)"))
        if oo ~= nil then
            CancelFilterRead("ACMSG_AAORDER_REQ")
            AP.autoSwap.orderWorst = (oo == 1)
            AP:Fire("AUTOSWAP_UPDATED", prefix)
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_AABOE = function(msg, prefix)
        local bb = tonumber(msg:match("(%d+)"))
        if bb ~= nil then AP.autoSwap.boeAllowed = (bb == 1); AP:Fire("AUTOSWAP_UPDATED", prefix) end
    end

    ADDON_MSG_HANDLERS.ASMSG_AS_STATE = function(msg, prefix)
        local u, q, sm, cf, ac = msg:match("(%d+) (%d+) (%d+) (%d+) (%d+)")
        if not u then return end
        AP.autoSwap.unlocked = (tonumber(u) or 0) ~= 0
        AP.autoSwap.sellMask = tonumber(q) or 0
        AP.autoSwap.srcMask = tonumber(sm) or 2
        AP.autoSwap.confirm = (tonumber(cf) or 1) ~= 0
        AP.autoSwap.active = (tonumber(ac) or 0) ~= 0
        AP:Fire("AUTOSWAP_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_AS_BL = function(msg, prefix)
        AP.autoSwap.blacklist, AP.autoSwap.blacklistByEntry = {}, {}
        for tok in msg:gmatch("[^,]+") do
            local _e, _t = tok:match("(%d+):(%-?%d+)")
            local eid = tonumber(_e)
            if eid then
                AP.autoSwap.blacklist[eid .. ":" .. (tonumber(_t) or 0)] = true
                AP.autoSwap.blacklistByEntry[eid] = true
            end
        end
        AP:Fire("AUTOSWAP_UPDATED", prefix)
    end

    ADDON_MSG_HANDLERS.ASMSG_FORGE_VIEW = function(msg)
        local ctx, payload = strsplit("\t", msg, 2)
        local tbl = (ctx == "TRADE") and AP.forgeViewTrade
            or (ctx == "TRADEP") and AP.forgeViewPlayerTrade
            or (ctx == "INSPECT") and AP.forgeViewInspect
            or nil
        if not tbl then return end
        for k in pairs(tbl) do tbl[k] = nil end
        if payload and payload ~= "" then
            for rec in payload:gmatch("[^;]+") do
                local sl, tier, at, bp = strsplit(":", rec)
                sl = tonumber(sl)
                if sl then tbl[sl] = { tier = tonumber(tier) or 0, at = tonumber(at) or 0, pct = tonumber(bp) or 0 } end
            end
        end
        AP:Fire("FORGE_VIEW_UPDATED", ctx)
    end

    local function SetInstanceRank(step, absorb, paragon)
        local prev = AP.instanceRank
        if not step and not prev then return end
        if prev and prev.step == step and prev.absorb == absorb and prev.paragon == paragon then return end
        AP.instanceRank = step and { step = step, absorb = absorb, paragon = paragon } or nil
        AP:Fire("XP_MODIFIERS_UPDATED")
    end
    ADDON_MSG_HANDLERS.ASMSG_TITAN_RANK = function(msg)
        if not AP.isHardmode then return end
        local _, _, maxRank, _, active, rows = strsplit("\t", msg, 6)
        active, maxRank = tonumber(active), tonumber(maxRank)
        if not active or not maxRank or active < 0 or active > maxRank or active % 1 ~= 0 then return end
        if active == 0 then SetInstanceRank(nil); return end
        for row in (rows or ""):gmatch("[^;]+") do
            local id, _, _, _, _, absorb, _, _, _, paragon = strsplit(":", row)
            if tonumber(id) == active then
                absorb, paragon = tonumber(absorb), tonumber(paragon)
                if absorb and absorb > 0 and paragon and paragon >= 0 then
                    SetInstanceRank(active, absorb, math.floor(paragon + 0.5))
                end
                return
            end
        end
    end
    ADDON_MSG_HANDLERS.ASMSG_PARAGON_DATA_RESPONSE = function(msg)
        local t = {}
        for k, v in msg:gmatch("([^:;]+):([^;]*)") do t[k] = v end
        if tonumber(t.level) then
            AP._observeSync("ACMSG_PARAGON_DATA_REQUEST", GetTime())
            AP.paragonMods = {
                level = tonumber(t.level), stat19 = tonumber(t.stat19), stat19Pending = tonumber(t.stat19Pending),
                dlvl = tonumber(t.dlvl), dlvlBonus = tonumber(t.dlvlBonus), mapXP = tonumber(t.mapXP),
                x2 = tonumber(t.x2), x2src = t.x2src,
            }
            SetParagonState(tonumber(t.level) or 0, tonumber(t.experience) or 0, tonumber(t.expMax) or 0, { isParagonHT = true, maxLvl = 1000, bonusPct = 0 })
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_PARAGON_XP = function(msg)
        local e, r, l = strsplit("\t", msg)
        local lv, ex, mx = tonumber(l), tonumber(e), tonumber(r)
        if lv and ex and mx then
            if AP.paragonMods then AP.paragonMods.level = lv end
            SetParagonState(lv, ex, mx, { isParagonHT = true, maxLvl = 1000, bonusPct = 0 })
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_NECK_INFO = function(msg)
        local lvl, cur, mx, mxx, bpp = strsplit(":", msg)
        local sd = rawget(_G, "serverData")
        local hasRealParagon = type(sd) == "table" and ((tonumber(sd.level) or 0) > 0 or (tonumber(sd.expMax) or 0) > 0)
        if not tonumber(lvl) or hasRealParagon or (AP.paragon and AP.paragon.isParagonHT) then return end
        local nl = tonumber(lvl) or 0
        if nl > 0 or not (AP.paragon and AP.paragon.loaded and (AP.paragon.level or 0) > 0) then
            SetParagonState(nl, tonumber(cur) or 0, tonumber(mx) or 0, {
                isParagonHT = false,
                maxLvl = tonumber(mxx) or 1000,
                bonusPct = tonumber(bpp) or 0,
            })
        end
    end

    ADDON_MSG_HANDLERS.ASMSG_LILY_WHERE = function(msg)
        local f = { strsplit("\t", msg) }
        if not (tonumber(f[1]) and tonumber(f[2]) and tonumber(f[3])) then return end
        local w = {
            equip = tonumber(f[1]) or 0, full = tonumber(f[2]) or 0,
            avg = math.floor((tonumber(f[3]) or 0) + 0.5), extra = tonumber(f[4]) or 0,
        }
        if f[5] == "w2" then
            w.v2 = true
            local wlCount = tonumber(f[12]) or 0
            w.worldLockedCount, w.worldLocked = wlCount, (wlCount ~= 0)
            local b = {}
            for x in (f[18] or ""):gmatch("%d+") do table.insert(b, tonumber(x) or 0) end
            w.gift, w.elixir, w.guildPct = b[1] or 0, b[2] or 0, b[3]
            w.extraKind, w.heroCat, w.catalog = tonumber(f[19]) or 1, tonumber(f[20]), tonumber(f[21])
            AP.guildAttuneBonusPct, AP.worldLocked80, AP.worldLocked80Count = w.guildPct or 0, w.worldLocked, wlCount
        end
        AP.mentorWhere = w
        AP:Fire("PARAGON_UPDATED", AP.paragon)
    end

    ADDON_MSG_HANDLERS.ASMSG_BAGUM_OPEN = function(msg)
        local a, b, c, d, f, tk, tc, tb, tl, de, x17, x18, x19, r1, r2, rv1, rv2, fee = strsplit("\t", msg)
        AP.bagum = {
            open = true,
            c = { tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0, tonumber(d) or 0 },
            frost = tonumber(f) or 0, tok = tonumber(tk) or 0,
            tcost = tonumber(tc) or 8, tback = tonumber(tb) or 6, tleft = tonumber(tl) or 0,
            dustEn = (tonumber(de) == 1),
            d = { tonumber(x17) or 0, tonumber(x18) or 0, tonumber(x19) or 0 },
            r1 = tonumber(r1) or 3, r2 = tonumber(r2) or 3,
            rev1 = tonumber(rv1) or 3, rev2 = tonumber(rv2) or 3,
            fee = tonumber(fee) or 1000000,
        }
        AP:Fire("BAGUM_UPDATED", true)
    end

    ADDON_MSG_HANDLERS.ASMSG_BAGUM_CLOSE = function()
        AP.bagum = AP.bagum or {}
        AP.bagum.open = false
        AP:Fire("BAGUM_UPDATED", false)
    end

    local function OnAddonMessage(prefix, msg)
        if type(msg) ~= "string" then return end
        local fn = ADDON_MSG_HANDLERS[prefix]
        if fn then fn(msg, prefix) end
    end

    local evFrame = CreateFrame("Frame")
    evFrame:RegisterEvent("ADDON_LOADED")
    evFrame:RegisterEvent("PLAYER_LOGIN")
    evFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    evFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    evFrame:RegisterEvent("PLAYER_TALENT_UPDATE")
    evFrame:RegisterEvent("CHAT_MSG_ADDON")
    evFrame:RegisterEvent("QUEST_QUERY_COMPLETE")
    evFrame:RegisterEvent("UNIT_AURA")
    evFrame:RegisterEvent("UPDATE_INSTANCE_INFO")
    evFrame:RegisterEvent("COMPANION_LEARNED")
    evFrame:RegisterEvent("COMPANION_UPDATE")
    evFrame:RegisterEvent("GUILDBANKFRAME_OPENED")
    evFrame:RegisterEvent("GUILDBANKBAGSLOTS_CHANGED")
    local pendingLoginSync = false
    local pendingQuestQuery = false
    local IsServerAddonMsg = AP.IsServerAddonMsg

    local function CheckAuraDailyGift()
        local ag = AP.activeGift
        local prevKey = ag and ag.key
        local prevElix = ag and ag.hasElixir
        local prevExp = ag and ag.hasExpElixir
        local prevHol = ag and ag.hasExpHoliday
        local prevNb = ag and ag.hasNewbieBless
        local g = AP:GetActiveDailyGift(true)
        if g.key ~= prevKey or g.hasElixir ~= prevElix
           or g.hasExpElixir ~= prevExp or g.hasExpHoliday ~= prevHol
           or g.hasNewbieBless ~= prevNb or g.professionPct ~= (ag and ag.professionPct) then
            AP:Fire("DAILY_GIFT_UPDATED", g)
        end
    end

    evFrame:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
        if event == "ADDON_LOADED" and a1 == "AttuneParser" then
            AttuneParserDB = AttuneParserDB or {}
            AttuneParserDB.itemStats = AttuneParserDB.itemStats or {}
            AttuneParserDB.itemClassMask = AttuneParserDB.itemClassMask or {}
            AttuneParserDB.seenSuffixes = AttuneParserDB.seenSuffixes or {}
            if not AttuneParserDB.trimmedEmptySuffixes then
                for id, rows in pairs(AttuneParserDB.seenSuffixes) do
                    if type(rows) == "table" and not next(rows) then AttuneParserDB.seenSuffixes[id] = nil end
                end
                AttuneParserDB.trimmedEmptySuffixes = true
            end
            AttuneParserDB.lastKnownTier = AttuneParserDB.lastKnownTier or {}
            AP:EnsureSettings()
            if type(AP.CompactItemStatsDB) == "function" then
                AP.CompactItemStatsDB(false)
            end
        elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
            if event == "PLAYER_ENTERING_WORLD" then
                local mods = AP.paragonMods
                if mods then
                    mods.dlvl, mods.dlvlBonus, mods.mapXP = nil, nil, nil
                    mods.x2, mods.x2src = nil, nil
                end
                SetInstanceRank(nil)
            end
            if event == "PLAYER_LOGIN" then AP.InstallWhisperObserver() end
            AP:EnsureSettings()
            HydrateAtlasFromSavedDB()
            local nowEv = (type(GetTime) == "function" and GetTime()) or 0
            AP:RequestRaidInfoSync(30)
            if nowEv - lastAutoPewSyncAt >= 60 then
                lastAutoPewSyncAt = nowEv
                local jitter = NameJitter(0.6)
                AP.After(4.2 + jitter, function()
                    AP:GetActiveDailyGift(true)
                    if AP.IsCombatLocked() then
                        pendingLoginSync = true
                    else
                        AP:RequestServerSync(false, { login = true })
                    end
                end, "ap_login_sync")
                if not questQueriedOnce then
                    AP.After(9.5, function()
                        if not questQueriedOnce and type(QueryQuestsCompleted) == "function" then
                            if AP.IsCombatLocked() then
                                pendingQuestQuery = true
                            else
                                RequestCompletedQuests()
                            end
                        end
                    end, "ap_quest_sync")
                end
                local function TryAutoBgScan(attempt)
                    if AP:GetSetting("autoWarmStats") == false then return end
                    if AP:IsStoreCacheBusy() and (attempt or 1) < 4 then
                        AP.After(8.0, function() TryAutoBgScan((attempt or 1) + 1) end, "ap_bg_stats_scan")
                        return
                    end
                    AP:StartBackgroundScan(true)
                end
                AP.After(24.0, function() TryAutoBgScan(1) end, "ap_bg_stats_scan")
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            ResumeServerReads()
            if pendingLoginSync then
                pendingLoginSync = false
                AP:RequestServerSync(false, { login = true })
            end
            if pendingQuestQuery and not questQueriedOnce and type(QueryQuestsCompleted) == "function" then
                pendingQuestQuery = false
                RequestCompletedQuests()
            end
        elseif event == "PLAYER_TALENT_UPDATE" then
            if AP._mem and AP._mem.absorbCache then
                local ac = AP._mem.absorbCache()
                for k in pairs(ac) do ac[k] = nil end
            end
            AP:InvalidateZoneCache(nil)
        elseif event == "UPDATE_INSTANCE_INFO" then
            lastRaidInfoAt = GetTime()
            AP._mem.normZoneLookup = nil
            AP:Fire("ATTUNE_UPDATED", "UPDATE_INSTANCE_INFO")
        elseif event == "COMPANION_LEARNED" or event == "COMPANION_UPDATE" then
            AP.ScheduleTalorianBridgeUpdate()
        elseif event == "GUILDBANKFRAME_OPENED" or event == "GUILDBANKBAGSLOTS_CHANGED" then
            AP.After(event == "GUILDBANKFRAME_OPENED" and 0.45 or 0.65, function()
                local nowGb = (type(GetTime) == "function" and GetTime()) or 0
                if event == "GUILDBANKFRAME_OPENED" or (nowGb - (AP._lastGbankSyncAt or 0)) >= 1.5 then
                    AP._lastGbankSyncAt = nowGb
                    AP:QueueServerRequest("ACMSG_FORGE_GSYNC")
                end
                AP:Fire("ATTUNE_UPDATED", event)
            end, "ap_gbank_sync")
        elseif event == "QUEST_QUERY_COMPLETE" then
            questQueriedOnce = true
            lastQuestQueryAt = GetTime()
            pendingQuestQuery = false
            if type(GetQuestsCompleted) == "function" then
                AP.questCompleted = {}
                pcall(GetQuestsCompleted, AP.questCompleted)
            end
            local sc = AP._mem and AP._mem.sourceCache
            if type(sc) == "table" then
                for k in pairs(sc) do sc[k] = nil end
            end
            local hqc = AP._mem and AP._mem.heavyQuestCache and AP._mem.heavyQuestCache()
            if type(hqc) == "table" then
                for k in pairs(hqc) do hqc[k] = nil end
            end
            AP:InvalidateZoneCache(nil)
            AP:Fire("ATTUNE_UPDATED", "QUEST_QUERY_COMPLETE")
        elseif event == "UNIT_AURA" and a1 == "player" then
            AP.AfterOnce(AP.IsInCombat() and 0.80 or 0.25, CheckAuraDailyGift, "ap_unit_aura")
        elseif event == "CHAT_MSG_ADDON" then
            if type(a1) == "string" and IsServerAddonMsg(a3, a4) then
                OnAddonMessage(a1, a2)
            end
        end
    end)

    SLASH_ATTUNEPARSER1 = "/ap"
    SLASH_ATTUNEPARSER2 = "/attuneparser"
    SLASH_ATTUNEPARSER3 = "/atp"
    SlashCmdList["ATTUNEPARSER"] = function(msg)
        local rawMsg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
        msg = AP.Norm(rawMsg)
        local bi = AP.Data and AP.Data.BuildInfo or {}
        if msg == "" or msg == "ui" or msg == "gui" or msg == "show" then
            if type(AP.ToggleUI) == "function" then
                AP:ToggleUI("top")
                return
            end
        elseif msg == "top" or msg == "summary" or msg == "bags" or msg == "sets" or msg == "settings" or msg == "server" then
            if type(AP.OpenUI) == "function" then
                AP:OpenUI(msg)
                return
            end
        elseif msg == "blocks" or msg == "setup" or msg == "wizard" or msg == "master" then
            if type(AP.ShowOnboardingWizard) == "function" then
                AP:ShowOnboardingWizard(true)
                return
            end
        elseif msg == "ver" or msg == "version" or msg == "github" or msg == "update" then
            if type(AP.CheckForUpdates) == "function" then
                AP:CheckForUpdates(true)
            end
            local rem = (type(AP.GetAvailableUpdateVersion) == "function") and AP:GetAvailableUpdateVersion() or nil
            local st = (type(AP.GetVersionSecurityStats) == "function") and AP:GetVersionSecurityStats() or nil
            local sigTag = ""
            if st then
                sigTag = st.authentic and " |cff4ade80[RSA OK]|r" or (" |cffff6b6b[подпись не валидна: " .. tostring(st.authReason or "err") .. " - рассылка отключена]|r")
                if (st.blockedCount or 0) > 0 then
                    sigTag = sigTag .. " |cff94a3b8(заблок. спам: " .. tostring(st.blockedCount) .. ")|r"
                end
            end
            AP.Chat(string.format(
                "|cff38bdf8[AttuneParser]|r Версия: |cffffffffv%s|r%s%s | Последний релиз: |cff38bdf8%s|r | По багам (TG): |cff38bdf8%s|r",
                tostring(AP.VERSION),
                rem and (" (|cff40ff40доступна v" .. tostring(rem) .. "|r)") or " (актуально)",
                sigTag,
                tostring(AP.RELEASES_URL or AP.GITHUB_URL or "https://github.com/Soodoqie/AttuneParser/releases/latest"),
                tostring(AP.TELEGRAM_URL or "https://t.me/sodooqie")
            ))
            if rem and type(AP.ShowUpdatePrompt) == "function" then
                AP:ShowUpdatePrompt(rem, true)
            elseif type(AP.ShowGithubLinkDialog) == "function" then
                AP:ShowGithubLinkDialog(rem)
            end
            return
        elseif msg == "config" or msg == "opt" or msg == "options" then
            if type(AP.OpenUI) == "function" then
                AP:OpenUI("settings")
                return
            end
        elseif msg == "minimap" then
            local nw = not AP:GetSetting("showMinimap")
            AP:SetSetting("showMinimap", nw)
            AP.Chat("|cff38bdf8[AttuneParser]|r Кнопка у миникарты: " .. (nw and "ВКЛ" or "ВЫКЛ"))
            return
        elseif msg == "auc" then
            local nw = not AP:GetSetting("showAuctionUI")
            AP:SetSetting("showAuctionUI", nw)
            AP.Chat("|cff38bdf8[AttuneParser]|r Панель аукциона: " .. (nw and "ВКЛ" or "ВЫКЛ"))
            return
        elseif msg == "aucreset" then
            AP:ResetAuctionPos()
            AP.Print("Позиция кнопки у аукциона сброшена.")
            return
        elseif msg == "aucdebug" then
            if type(AP.DebugAuction) == "function" then
                AP:DebugAuction()
            end
            return
        elseif msg == "ejdebug" then
            if type(AP.DebugEJ) == "function" then
                AP:DebugEJ()
            end
            return
        elseif msg:sub(1, 2) == "ej" or msg:sub(1, 7) == "journal" then
            local q = rawMsg:gsub("^%S+%s*", "")
            if type(AP.OpenEncounterJournal) == "function" then
                AP:OpenEncounterJournal(q ~= "" and q or nil)
            end
            return
        end
        if msg == "" or msg == "status" then
            local active, done, tot = AP:GetScanProgress()
            local acct = AP:GetAbsorbedAccountStats()
            AP.Chat(string.format(
                "|cff38bdf8[AttuneParser]|r v%s | База: %d предм. | Тиры: %d%%/%d%%/%d%%/%d%% (%s) | Поглощено: %d | Скан: %s (%d/%d)",
                AP.VERSION, bi.items or 0,
                AP.TIER_PCT[0], AP.TIER_PCT[1], AP.TIER_PCT[2], AP.TIER_PCT[3], AP.TIER_SOURCE,
                acct.statsCount or 0, active and "идет" or "пауза/готов", done, tot
            ))
        elseif msg == "rec" or msg == "new" then
            local list = AP:GetRecommendations({ mode = "new", onlyInstances = true, limit = 8 })
            AP.Chat("|cffffd200[AttuneParser] Топ инстов (Новые вещи):|r")
            for i, z in ipairs(list) do
                AP.Chat(string.format(
                    "  #%d |cffffffff%s|r: |cff40ff40+%d новых|r (+%d статов, макс +%d), Ковка: %d",
                    i, z.zoneName, z.newCount, z.newImmediateStats, z.newMaxStats, z.forgeCount
                ))
            end
        elseif msg == "topforge" then
            local list = AP:GetRecommendations({ mode = "forge", onlyInstances = true, limit = 8 })
            AP.Chat("|cffffd200[AttuneParser] Топ инстов (Ковка до Титанического 90%%):|r")
            for i, z in ipairs(list) do
                AP.Chat(string.format(
                    "  #%d |cffffffff%s|r: |cffffd200%d на ковку|r (осталось +%d статов)",
                    i, z.zoneName, z.forgeCount, z.forgeRemainStats
                ))
            end
        elseif msg == "noreq" then
            local nr = AP:GetNoReqLevelItems()
            AP.Chat(string.format(
                "|cffffd200[AttuneParser] Предметы без требуемого ур. (req<=1):|r Новые=%d, Ковка=%d, Титаник=%d",
                #nr.newItems, #nr.forgeItems, nr.completedCount
            ))
            for i = 1, math.min(8, #nr.newItems) do
                local it = nr.newItems[i]
                AP.Chat(string.format("  |cff40ff40[Новый]|r [%d] %s (ilvl %d, статы %d)", it.itemId, it.name, it.ilvl, it.coreStatsSum))
            end
        elseif msg == "scan" then
            AP:InvalidateCaches(false)
            local n = AP:StartBackgroundScan()
            AP.Chat("|cff38bdf8[AttuneParser]|r Фоновый до-скан запущен (" .. n .. " предметов вне кэша).")
        elseif msg == "bagslist" or msg == "bags" then
            local rawCands = AP:GetOwnedUpgradeCandidates(nil, true)
            local cands = {}
            for _, it in ipairs(rawCands) do
                local isMk = (AP.IsMorKelItem and AP:IsMorKelItem(it.itemId)) or (AP.MORKEL_ITEMS and AP.MORKEL_ITEMS[it.itemId])
                if not isMk then table.insert(cands, it) end
            end
            AP.Chat(string.format("|cffffd200[AttuneParser] Ваши вещи для поглощения и ковки: %d|r", #cands))
            local wMap = {
                petloot = "Сборщик", itembank = "Банк вещей", bank = "Банк",
                guild = "Гильдбанк", equip = "Надетые", bag = "Сумка",
            }
            for i = 1, math.min(10, #cands) do
                local it = cands[i]
                local wLbl = wMap[it.where or "bag"] or "Сумка"
                local blTag = it.isBlacklisted and " |cffff6060[Черный список]|r" or ""
                if it.canGainNow then
                    AP.Chat(string.format("  [%s] %s (%s -> +%d%%, +%d статов)%s", wLbl, it.name, it.instanceTierName or "?", it.gainNowPct or 0, it.gainNowStats or 0, blTag))
                else
                    AP.Chat(string.format("  [%s] %s (нужна ковка, до 90%%: +%d статов)%s", wLbl, it.name, it.remainStats or 0, blTag))
                end
            end
        elseif msg == "milestones" or msg == "ms" or msg == "rewards" or msg == "вехи" or msg == "ms ui" then
            if (msg == "rewards" or msg == "вехи" or msg == "ms ui") and type(AP.OpenMilestonesFrame) == "function" then
                AP:OpenMilestonesFrame()
                return
            end
            local ms = AP:GetMilestonesSummary()
            if not ms.loaded then
                AP.Print("Вехи еще не загружены с сервера (/ap sync).")
            else
                local extra = ""
                if ms.atzOn then
                    extra = string.format(" | в титане=%d | Эмбл. льда=%d/%d | разделов к сбору=%d%s",
                        ms.titanDone or 0, ms.atzWeek or 0, ms.atzCap or 0, ms.claimableZone or 0,
                        (ms.capBlockedZone or 0) > 0 and (" (лимит: " .. ms.capBlockedZone .. ")") or "")
                end
                AP.Chat(string.format("|cff38bdf8[AttuneParser]|r Вехи: поглощено=%d, доступно наград=%d%s%s",
                    ms.done or 0, ms.claimable or 0,
                    ms.nextNeed and string.format(", след. веха на %d (ост. %d)", ms.nextNeed, ms.nextRemain) or "",
                    extra))
            end
        elseif msg == "gift" or msg == "gifts" then
            local g = AP:GetActiveDailyGift(true)
            local st = AP:GetForgeMaterialStock()
            local eq = AP:GetEquippedAttuneProgress(g)
            if g.active then
                AP.Chat(string.format("|cff38bdf8[AttuneParser]|r %s (ост. %s)%s", g.name or "Дар", g.remText or "?", (g.desc and g.desc ~= "") and (" - " .. g.desc) or ""))
            else
                AP.Print("Активный Дар недели на персонаже не найден.")
            end
            local px = AP:GetParagonXPBreakdown(eq)
            local attune, paragon = AP.FormatXPBonuses(eq, px)
            AP.Chat(string.format("  Пыль: Мерцающая=%d, Пылающая=%d, Астральная=%d (обмен %d:1/%d:1: Астральная +%d, Титан=%d) | Сундуки=%d",
                st.dustEpic, st.dustLeg, st.dustTit, st.rate1 or 3, st.rate2 or 3, st.craftableTit or 0, st.totalTitPotential or 0, st.titanBoxes))
            local reward = eq.guildKnown and ("За обычное задание каждой вещи до " .. eq.normalXP .. " опыта. ") or "Поглощение. "
            AP.Chat(reward .. attune)
            AP.Chat("Парагон за убийства. " .. paragon)
        elseif msg == "info" or msg == "spec" then
            local cat = AP:GetAccountCatalogSummary()
            local par = AP:GetParagonInfo()
            local sp = AP:GetPlayerSpecInfo()
            local as = AP:GetAutoSwapSummary()
            AP.Print(string.format("Каталог: %d/%d (%d%%) | Аккаунт=%d, Герой=%d | Доп. уровень %d (%d/%d) | Спек: %s%s | Автопоглощение: %s (ЧС=%d)",
                cat.doneBase, cat.totalBase, cat.pctBase, cat.acc, cat.hero, par.level, par.curXP, par.maxXP,
                sp.specName or "?", sp.isCustomLegion and " [Legion]" or "",
                as.on and "ВКЛ" or (as.on == false and "ВЫКЛ" or "?"), as.blacklistCount or 0))
        elseif msg == "claim" then
            local n = AP:ClaimAllMilestones()
            AP.Chat(string.format("|cff38bdf8[AttuneParser]|r Отправлено запросов на сбор вех: %d", n))
        elseif msg == "sync" then
            AP:RequestServerSync(true)
            AP.Print("Запрошена синхронизация с сервером.")
        else
            AP.Print("Команды: /ap (окно) | /ap stats (расчёт статов) | /ap bags (сумки) | /ap sets (сеты T9/T10) | /ap server (события) | /ap info | /ap gift | /ap sync | /ap ej (путеводитель) | /ap auc (аукцион)")
        end
    end
end
