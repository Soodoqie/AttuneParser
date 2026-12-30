-- AttuneParser_Valdris.lua - Автоулучшение у Валдриса (Custom_ItemProgress), выбор вещей, Alt-клик и Мор'Кель
local AP = rawget(_G, "AttuneParser")
if not AP or not AP.ModuleLoaded or not AP.serverSync or not AP.serverSync.bankIncomplete then return end

local function Now()
    return (type(GetTime) == "function" and GetTime()) or 0
end

local function SnapshotBagLinks(requireLoaded)
    local snap = {}
    if type(GetContainerNumSlots) == "function" and type(GetContainerItemLink) == "function" then
        for b = 0, 4 do
            local nS = GetContainerNumSlots(b) or 0
            for s = 1, nS do
                local lk = GetContainerItemLink(b, s)
                if lk then
                    snap[b * 100 + s] = lk
                elseif requireLoaded and GetContainerItemInfo then
                    local icon, _, locked = GetContainerItemInfo(b, s)
                    if icon or locked then return nil end
                end
            end
        end
    end
    return snap
end

local PS = AP.Skin
local SendAddonWhisp = AP.SendServerWhisp or AP._SendServerWhisp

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
    -- custom_item_progress.cpp: 9 can depend on class, 10 on tier, 21 on template.
    local IPROG_ST = {
        OK            = 0,
        THROTTLED     = 2,
        BUSY          = 3,
        NOT_ELIGIBLE  = 9,
        NO_RULE       = 10,
        NO_RESOURCES  = 13,
        UNSUPPORTED   = 21,
        ABSORBED_MAX  = 25,
        REFUND_LOCKED = 26,
    }
    -- Matches Custom_ItemProgress.lua:570: only statuses evaluated AFTER ForgeCacheGet report real cur tier
    local IPROG_TIER_KNOWN = {
        [0]  = true,
        [10] = true,
        [11] = true,
        [12] = true,
        [13] = true,
        [25] = true,
    }
    local function MarkValdrisSkipItem(entryId, sfx, curTier, reason)
        local eid = tonumber(entryId) or 0
        if eid <= 0 then return end
        vp.skipItem = vp.skipItem or {}
        vp.skipItem[eid .. ":" .. (tonumber(sfx) or 0) .. ":" .. (tonumber(curTier) or 0)] = reason
    end
    local function MarkValdrisSkipAnyTier(entryId, sfx, reason)
        local eid = tonumber(entryId) or 0
        if eid <= 0 then return end
        vp.skipItemAny = vp.skipItemAny or {}
        vp.skipItemAny[eid .. ":" .. (tonumber(sfx) or 0)] = reason
    end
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
    -- Zero is a real suffix. A bank location without metadata is not a plain item.
    local function Matches(link, entry, suffix)
        return link and entry and AP.ExtractItemId(link) == entry
            and (suffix == nil or AP.ExtractSuffix(link) == suffix)
    end

    local function RememberBagTier(bag, slot, link, tier)
        AP.forgeBag, AP.forgeBagEid, AP.forgeBagSuffix = AP.forgeBag or {}, AP.forgeBagEid or {}, AP.forgeBagSuffix or {}
        AP.forgeBag[bag] = AP.forgeBag[bag] or {}
        AP.forgeBagEid[bag] = AP.forgeBagEid[bag] or {}
        AP.forgeBagSuffix[bag] = AP.forgeBagSuffix[bag] or {}
        AP.forgeBag[bag][slot] = tier
        AP.forgeBagEid[bag][slot] = AP.ExtractItemId(link)
        AP.forgeBagSuffix[bag][slot] = AP.ExtractSuffix(link)
    end

    local function ResolveBagForge(bag, slot, eid, link)
        if bag ~= nil and slot ~= nil and vp.recentUpgradedSlot then
            local ru = vp.recentUpgradedSlot[bag .. ":" .. slot]
            if ru and (not link or not ru.sfx or AP.ExtractSuffix(link) == ru.sfx) then
                local now = Now()
                if (ru.untilAt or 0) > now and ((not eid) or ru.eid == eid) then
                    return tonumber(ru.tier) or 0
                elseif (ru.untilAt or 0) <= now then
                    vp.recentUpgradedSlot[bag .. ":" .. slot] = nil
                end
            end
        end
        local fEid = (bag and slot and AP.forgeBagEid and AP.forgeBagEid[bag]) and AP.forgeBagEid[bag][slot]
        local suffix = AP.forgeBagSuffix and AP.forgeBagSuffix[bag] and AP.forgeBagSuffix[bag][slot]
        if suffix and link and AP.ExtractSuffix(link) ~= suffix then return 0 end
        local eidMatch = (not eid) or (fEid == nil) or (fEid == eid)
        local t = (eidMatch and bag and slot and AP.forgeBag and AP.forgeBag[bag]) and AP.forgeBag[bag][slot] or nil
        if t == nil and bag == -1 and slot and AP.forgeEquip then
            t = AP.forgeEquip[38 + slot]
        end
        return (t ~= nil) and (tonumber(t) or 0) or 0
    end
    local function ResolveEquipForge(invSlot, eid, link)
        local eqEid = (invSlot and AP.forgeEquipEid) and AP.forgeEquipEid[invSlot] or nil
        if eqEid and eid and eqEid ~= eid then return 0 end
        local suffix = AP.forgeEquipSuffix and AP.forgeEquipSuffix[invSlot]
        if suffix and link and AP.ExtractSuffix(link) ~= suffix then return 0 end
        local t = nil
        if invSlot and AP.forgeEquip and AP.forgeEquip[invSlot] ~= nil then
            t = tonumber(AP.forgeEquip[invSlot]) or 0
        elseif AP.forgeMapLoaded then
            return 0
        elseif invSlot and SS.ib and SS.ib.worn and SS.ib.worn[invSlot] ~= nil then
            t = tonumber(SS.ib.worn[invSlot]) or 0
        else
            local pib = rawget(_G, "PRIME_ItemBank")
            if invSlot and type(pib) == "table" and type(pib.worn) == "table" and pib.worn[invSlot - 1] ~= nil then
                t = tonumber(pib.worn[invSlot - 1]) or 0
            elseif (not AP.forgeMapLoaded) and eid and AP.forgeByEntry and AP.forgeByEntry[eid] ~= nil then
                t = tonumber(AP.forgeByEntry[eid]) or 0
            end
        end
        return t or 0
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

    local function PurgeTransientValdrisKnownSkip()
        local db = rawget(_G, "AttuneParserDB")
        local ks = type(db) == "table" and db.valdrisKnownSkip
        if type(ks) ~= "table" then return end
        -- Old account-wide code 9 records do not identify the class that was denied.
        for k, v in pairs(ks) do
            if v ~= IPROG_ST.UNSUPPORTED then ks[k] = nil end
        end
    end

    local function SaveValdrisKnownSkip(eid, st)
        if st == IPROG_ST.NOT_ELIGIBLE then
            -- IP_BLACKLISTED also covers AttuneClassCanUse. Keep it for this login only.
            vp.classDenied = vp.classDenied or {}
            vp.classDenied[eid] = true
            return
        end
        if st ~= IPROG_ST.UNSUPPORTED then return end
        local db = rawget(_G, "AttuneParserDB")
        if type(db) == "table" then
            db.valdrisKnownSkip = db.valdrisKnownSkip or {}
            db.valdrisKnownSkip[eid] = st
        end
    end

    local function IsMorKelOrNoRuleItem(eid, curTier)
        if not eid or eid <= 0 then return true, "no_rule" end
        if AP:IsMorKelItem(eid) then return true, "morkel" end
        if (vp.classDenied and vp.classDenied[eid]) or (eid >= 1702000 and eid <= 1702999) then return true, "no_rule" end
        if curTier ~= nil and vp.sessionNoRule and vp.sessionNoRule[eid .. ":" .. (tonumber(curTier) or 0)] then
            return true, "no_rule"
        end
        return false, nil
    end
    PurgeTransientValdrisKnownSkip()

    local refundScanTip = nil
    local function EnsureRefundScanTip()
        if refundScanTip then return refundScanTip end
        if type(CreateFrame) ~= "function" then return nil end
        refundScanTip = CreateFrame("GameTooltip", "AP_ValdrisRefundScanTip", UIParent, "GameTooltipTemplate")
        return refundScanTip
    end

    local function ParseDurationFromText(low)
        local h = tonumber(low:match("(%d+)%s*ч"))
            or tonumber(low:match("(%d+)%s*hr"))
            or tonumber(low:match("(%d+)%s*hour"))
            or tonumber(low:match("(%d+)%s*h[%s%.,%)]")) or tonumber(low:match("(%d+)%s*h$")) or 0
        local m = tonumber(low:match("(%d+)%s*мин"))
            or tonumber(low:match("(%d+)%s*min"))
            or tonumber(low:match("(%d+)%s*м[%s%.,%)]")) or tonumber(low:match("(%d+)%s*м$"))
            or tonumber(low:match("(%d+)%s*m[%s%.,%)]")) or tonumber(low:match("(%d+)%s*m$")) or 0
        local s = tonumber(low:match("(%d+)%s*сек"))
            or tonumber(low:match("(%d+)%s*sec"))
            or tonumber(low:match("(%d+)%s*с[%s%.,%)]")) or tonumber(low:match("(%d+)%s*с$"))
            or tonumber(low:match("(%d+)%s*s[%s%.,%)]")) or tonumber(low:match("(%d+)%s*s$")) or 0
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
        local now = Now()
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

        if locKey and not AP.IsInCombat() then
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
                local nL = 0
                if ok then
                    nL = (type(tip.NumLines) == "function" and tip:NumLines()) or 0
                    for i = 2, nL do
                        local fs = _G["AP_ValdrisRefundScanTipTextLeft" .. i]
                        local rawT = fs and type(fs.GetText) == "function" and fs:GetText()
                        local txt = (type(rawT) == "string" and rawT ~= "") and rawT or (tip.lines and tip.lines[i]) or nil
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
                if (not ok) or nL < 2 then
                    return rec, now, locKey, false
                end
                -- Preserve server-confirmed refund/trade block until its expiry if tooltip didn't show a timer line
                if rec and rec.serverConfirmed and refundSec == 0 and tradeSec == 0 then
                    local prevMax = math_max(rec.refundUntil or 0, rec.tradeUntil or 0, rec.untilAt or 0)
                    if prevMax > now then
                        rec.checkAt = now + math.min(prevMax - now, 15)
                        return rec, now, locKey, true
                    end
                end
                local maxSec = math_max(refundSec, tradeSec)
                local newRec = {
                    link = link,
                    eid = eid,
                    untilAt = (refundSec > 0) and (now + refundSec) or 0,
                    refundUntil = (refundSec > 0) and (now + refundSec) or 0,
                    tradeUntil = (tradeSec > 0) and (now + tradeSec) or 0,
                    checkAt = now + ((maxSec > 0) and math.min(maxSec, 15) or 20),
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
        local now = Now()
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
                serverConfirmed = true,
            }
        end
        return remSec
    end

    local function MarkValdrisRefundBlocked(bag, slot, invSlot, link, eid)
        local now = Now()
        vp.refundBlocked = vp.refundBlocked or {}
        vp.refundBlockedByEntry = vp.refundBlockedByEntry or {}
        local locKey = invSlot and ("eq:" .. invSlot) or ((bag ~= nil and slot ~= nil) and ("b:" .. bag .. ":" .. slot) or nil)
        if locKey then vp.refundBlocked[locKey] = nil end
        local isRef, remSec, lbl = AP:GetItemRefundRemaining(bag, slot, invSlot, link, eid)
        if not isRef or remSec <= 0 then
            remSec = 90
            lbl = FormatRefundRemShort(remSec)
            if locKey then
                vp.refundBlocked[locKey] = { link = link, eid = eid, untilAt = now + remSec, refundUntil = now + remSec, tradeUntil = 0, checkAt = now + 15, serverConfirmed = true }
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

    local function FormatMissingCost(costList)
        if type(costList) ~= "table" then return nil, nil end
        for i = 1, #costList do
            local c = costList[i]
            if c and (c.have or 0) < (c.need or 0) then
                local rName = (c.entry and type(GetItemInfo) == "function") and GetItemInfo(c.entry) or nil
                rName = rName or ("реагент #" .. tostring(c.entry or "?"))
                return string.format("%s (%d/%d)", rName, c.have or 0, c.need or 0), c.entry
            end
        end
        return nil, nil
    end

    local RefreshValdrisBar, RefreshValdrisPicker, RefreshValdrisRunningBtn, RequestValdrisUiRefresh

    local function SendIProgSrv(prefix, body)
        if type(AP.SendPrimeMessage) == "function" then
            return AP.SendPrimeMessage(prefix, body or "")
        end
        if type(SendServerMessage) == "function" then
            return pcall(SendServerMessage, prefix, body or "")
        end
        return SendAddonWhisp(prefix, body or "")
    end

    -- OnShow and the native ItemProgress panel can start the same read.
    -- Keep timeouts and post-action refreshes independent of this guard.
    local function RequestOpenRead(prefix)
        local last = AP:GetLastReadAt(prefix, "")
        if last and GetTime() - last < 2 then return end
        if prefix == "ACMSG_FORGE_SYNC" then
            AP.SendPrimeMessage(prefix)
        elseif SendIProgSrv(prefix, "") then
            vp.lastSyncAt = GetTime()
        end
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
        if AP.IsInCombat() then return true, "combat" end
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

    local function IsBagSlotLocked(bag, slot)
        if not bag or not slot or type(GetContainerItemInfo) ~= "function" then return false end
        local _, _, lck = GetContainerItemInfo(bag, slot)
        return (lck == true or lck == 1)
    end

    local function FindFreeNormalBagSlot()
        local now = GetTime()
        local skipRestored = (vp.lastRestoreBag ~= nil and vp.lastRestoreSlot ~= nil and now < ((vp.lastRestoreAt or 0) + 0.8))
        local fallbackB, fallbackS = nil, nil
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
                    if not (type(GetContainerItemLink) == "function" and GetContainerItemLink(bag, slot))
                       and not IsBagSlotLocked(bag, slot) then
                        if skipRestored and bag == vp.lastRestoreBag and slot == vp.lastRestoreSlot then
                            if not fallbackB then fallbackB, fallbackS = bag, slot end
                        else
                            return bag, slot
                        end
                    end
                end
            end
        end
        return fallbackB, fallbackS
    end

    local function ClearCursorSafe()
        if type(CursorHasItem) == "function" and CursorHasItem() and type(ClearCursor) == "function" then
            ClearCursor()
        elseif type(ClearCursor) == "function" then
            ClearCursor()
        end
    end

    local function CropText(s, maxChars)
        return AP.Utf8CropChars(s, maxChars or 32)
    end

    local VALDRIS_DEFAULT_MARGIN = 0.15
    local VALDRIS_MAX_MARGIN = 0.65
    local VALDRIS_WHISP_GAP = 0.42
    local VALDRIS_MIN_DELAY = 0.5
    local VALDRIS_MAX_DELAY = 10.0
    local VALDRIS_DELAY_PRESETS = { 0, 2.2, 2.5, 3.0, 3.2, 3.5, 4.0, 5.0 }

    local function GetValdrisWhisperWait(now)
        local lastW = math_max(
            AP._lastAddonWhispAt or 0,
            vp.lastDoSentAt or 0,
            vp.lastIbSendAt or 0,
            vp.lastSyncAt or 0
        )
        local waitW = (lastW > 0) and ((lastW + VALDRIS_WHISP_GAP) - now) or 0
        local syncExp = vp.bagForgeSyncExpectedAt or 0
        if syncExp > now then
            waitW = math_max(waitW, syncExp - now)
        end
        return waitW
    end

    local function RefreshValdrisWhisperHold(now)
        if not vp.running then return end
        local untilAt = (now or GetTime()) + 1.5
        vp.whisperHoldAt = untilAt
        if (AP._whisperHoldUntil or 0) < untilAt then
            AP._whisperHoldUntil = untilAt
        end
    end

    local function ReleaseValdrisWhisperHold()
        if vp.whisperHoldAt and (AP._whisperHoldUntil or 0) <= (vp.whisperHoldAt + 0.05) then
            AP._whisperHoldUntil = 0
        end
        vp.whisperHoldAt = nil
    end

    function AP:GetValdrisDelaySec()
        local raw = tonumber(AP:GetSetting("valdrisDelaySec")) or 0
        if raw <= 0 then return 0 end
        if raw < VALDRIS_MIN_DELAY then raw = VALDRIS_MIN_DELAY
        elseif raw > VALDRIS_MAX_DELAY then raw = VALDRIS_MAX_DELAY end
        return math_floor(raw * 10 + 0.5) / 10
    end

    function AP:GetValdrisEffectiveDelay()
        local thrMs = vp.hello and vp.hello.throttleMs
        local serverBase = (thrMs ~= nil and thrMs >= 0) and (thrMs / 1000) or 3.0
        local custom = AP:GetValdrisDelaySec()
        if custom > 0 then
            -- A manual preference cannot shorten the server's per-account limit.
            return math_max(custom, serverBase), true, serverBase, 0
        end
        if thrMs == 0 then
            return 0.05, false, 0, 0.05
        end
        local margin = math_max(VALDRIS_DEFAULT_MARGIN, vp.throttleMargin or VALDRIS_DEFAULT_MARGIN)
        return serverBase + margin, false, serverBase, margin
    end

    function AP:SetValdrisDelaySec(sec)
        local raw = tonumber(sec) or 0
        local val = 0
        if raw > 0 then
            if raw < VALDRIS_MIN_DELAY then raw = VALDRIS_MIN_DELAY
            elseif raw > VALDRIS_MAX_DELAY then raw = VALDRIS_MAX_DELAY end
            val = math_floor(raw * 10 + 0.5) / 10
        end
        AP:SetSetting("valdrisDelaySec", val)
        vp.throttleSec = AP:GetValdrisEffectiveDelay()
        if RefreshValdrisBar then RefreshValdrisBar() end
        AP:Fire("SERVER_SYNC_UPDATED", "VALDRIS_DELAY")
        return val
    end

    function AP:CycleValdrisDelaySec(dir)
        local cur = AP:GetValdrisDelaySec()
        local idx = 1
        for i, p in ipairs(VALDRIS_DELAY_PRESETS) do
            if math.abs(p - cur) < 0.05 then
                idx = i
                break
            elseif p > cur then
                idx = (dir and dir < 0) and i or math_max(1, i - 1)
                break
            end
        end
        local step = (dir and dir < 0) and -1 or 1
        local nxt = ((idx - 1 + step) % #VALDRIS_DELAY_PRESETS) + 1
        return AP:SetValdrisDelaySec(VALDRIS_DELAY_PRESETS[nxt])
    end

    function AP:GetValdrisMaxTier()
        local t = tonumber(AP:GetSetting("valdrisMaxTier")) or 3
        if t < 1 then t = 1 elseif t > 3 then t = 3 end
        return math_floor(t)
    end

    local function ResetTierCache()
        vp.blockedByTier = {}
        vp.blockedRules = {}
        vp.zeroReagents = {}
        vp.noResDeprio = {}
        vp.noResAnnounced = {}
        vp.noResSkippedCount = 0
        vp.absorbedMaxSession = {}
        vp.sortMetaCache = {}
        vp.readyInfo = {}
    end

    -- A restart can still owe an equipped item or a bank return. Clear
    -- those separately only when a session really ends.
    local function ClearPendingActions()
        vp.inFlightQuery = nil
        vp.inFlightDo = nil
        vp.pendingUnequip = nil
        vp.pendingBankTake = nil
        vp.pendingBankReturn = nil
        vp.pendingRelocate = nil
        vp.deferredDo = nil
    end

    -- Only a real transaction (with its identity) survives rescan/reopen.
    -- Incomplete state left by an interrupted setup can still be reset.
    local function HasPendingMove()
        return vp.batch or (vp.deferredDo and vp.deferredDo.guid)
            or (vp.pendingRelocate and vp.pendingRelocate.entry)
            or (vp.pendingBankTake and vp.pendingBankTake.guid)
            or (vp.pendingBankReturn and vp.pendingBankReturn.entry)
            or (vp.pendingUnequip and vp.pendingUnequip.link)
            or (vp.activeEquippedRestore and vp.activeEquippedRestore.link)
            or (vp.activeBankReturn and vp.activeBankReturn.link)
    end

    local function ClearAllActions()
        ClearPendingActions()
        vp.activeEquippedRestore = nil
        vp.activeBankReturn = nil
    end

    function AP:SetValdrisMaxTier(tier)
        local t = math_floor(tonumber(tier) or 3)
        if t < 1 then t = 1 elseif t > 3 then t = 3 end
        AP:SetSetting("valdrisMaxTier", t)
        vp.skip = {}
        ResetTierCache()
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
        local rec = (eid and type(AP.ParseItemRecord) == "function") and AP.ParseItemRecord(eid) or nil
        if (not q or q <= 0) and rec and (rec.quality or 0) > 0 then
            q = rec.quality
        end
        if (not il or il <= 0) and rec and (rec.ilvl or 0) > 0 then
            il = rec.ilvl
        end
        -- Base stats already live in the catalogue. Cache only exact scaled
        -- variants so sorting two copies does not rescan both tooltips each time.
        local coreSum = rec and rec.coreSum or 0
        if eid and type(AP.GetItemStats) == "function" and ((sfx or 0) ~= 0 or not (rec and rec.coreSum)) then
            local factor = (sfx or 0) < 0 and AP.ExtractSuffixFactor and AP.ExtractSuffixFactor(link) or 0
            local key = factor ~= 0 and (eid .. ":" .. sfx .. ":" .. factor)
            local cached = key and vp.sortMetaCache and vp.sortMetaCache[key]
            if cached then
                coreSum = cached
            else
                coreSum = select(2, AP:GetItemStats(eid, link or sfx)) or 0
                if key and coreSum > 0 and AP.GetSeenSuffix and AP.GetSeenSuffix(eid, sfx, factor) then
                    vp.sortMetaCache = vp.sortMetaCache or {}
                    vp.sortMetaCache[key] = coreSum
                end
            end
        end
        return q or 0, il or 0, coreSum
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

    local function IsIBItemFlagsEligible(it)
        if type(it) ~= "table" or it.flags == nil then return true end
        local fl = tonumber(it.flags)
        if not fl then return true end
        -- Custom_ItemBank.lua:176,197,357: bit 0 (1) = usable by class, bit 4 (16) = server-confirmed attunable
        return AP.HasBit(fl, 0) and AP.HasBit(fl, 4)
    end

    local function EvalItemForValdris(eid, sfx, bagForge, wantMax, link, equipLoc, bag, slot, invSlot, isBank)
        if not eid or eid <= 0 or (eid >= 1702000 and eid <= 1702999) then
            return false, "no_rule"
        end
        local skipSet, skipWhy = IsMorKelOrNoRuleItem(eid, bagForge)
        if skipSet then
            return false, skipWhy or "morkel"
        end
        local fnNoAtt = rawget(_G, "ATC_NoAttune")
        if type(fnNoAtt) == "function" then
            local okNo, isNo = pcall(fnNoAtt, link or ("item:" .. eid), eid)
            if okNo and isNo then
                return false, "no_attune"
            end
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
        if vp.running and vp.skipItemAny and vp.skipItemAny[eid .. ":" .. (tonumber(sfx) or 0)] then
            return false, "skipped"
        end
        if vp.running and vp.skipItem and vp.skipItem[eid .. ":" .. (tonumber(sfx) or 0) .. ":" .. (tonumber(bagForge) or 0)] then
            return false, "skipped"
        end
        if vp.running and vp.ruleByItem then
            local knownRule = vp.ruleByItem[eid .. ":" .. bagForge]
            if knownRule then
                if vp.blockedRules and vp.blockedRules[knownRule] then
                    return false, "no_res"
                end
                if vp.zeroReagents and vp.ruleCostByRule and vp.ruleCostByRule[knownRule] then
                    local rc = vp.ruleCostByRule[knownRule]
                    for i = 1, #rc do
                        if rc[i] and rc[i].entry and vp.zeroReagents[rc[i].entry] then
                            vp.blockedRules = vp.blockedRules or {}
                            vp.blockedRules[knownRule] = true
                            vp.noResSkippedCount = (vp.noResSkippedCount or 0) + 1
                            return false, "no_res"
                        end
                    end
                end
            end
        end
        local status, highest = _G.CustomAttuneItemStatus, _G.CustomAttuneAbsorbedTier
        if type(status) == "function" then
            local ok, done, cant, _, attunable = pcall(status, eid, bagForge, sfx)
            if not ok or not attunable or cant then return false, "no_attune" end
            -- The native progress row may precede the account completion marker.
            -- Completing a higher tier credits lower tiers of this exact variant.
            local absorbed = -1
            if type(highest) == "function" then
                local valid, tier = pcall(highest, eid, sfx)
                if valid and type(tier) == "number" then absorbed = tier end
            end
            if not done and absorbed < bagForge then return false, "unabsorbed" end
            if absorbed >= wantMax then return false, "max_tier" end
            local valid, atGoal = pcall(status, eid, wantMax, sfx)
            if valid and atGoal then return false, "max_tier" end
        else
            local st = AP.GetItemServerStatus and AP:GetItemServerStatus(eid, sfx)
            if not st or (st.doneTier or -1) < bagForge then return false, "unabsorbed" end
            if st.isCompleted or st.doneTier >= wantMax then return false, "max_tier" end
        end
        if not isBank then
            local isRef, _, refLbl = AP:GetItemRefundRemaining(bag, slot, invSlot, link, eid)
            if isRef then
                return false, "refund_timer", refLbl
            end
        end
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
        if tries >= 6 then
            return seenWarm, false
        end
        if seenWarm < 40 and SS._ibWarmCache then
            vp.warmAttempts[eid] = tries + 1
            seenWarm = seenWarm + 1
            SS._ibWarmCache("item:" .. eid)
        end
        return seenWarm, true
    end

    local function ResolveItemEquipMeta(link, eid)
        if type(GetItemInfo) ~= "function" then return nil, nil, nil, nil end
        local name, _, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(link)
        if (not equipLoc or equipLoc == "") and eid then
            name, _, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(eid)
        end
        return name, q, ilvl, equipLoc
    end

    local function CheckValdrisEligibleEid(eid)
        if not IsValdrisDispTabOpen() and eid then
            local skip, skipWhy = IsMorKelOrNoRuleItem(eid)
            if skip then
                return false, (skipWhy == "morkel") and "Эту вещь улучшает другой мастер (не Прогрессия)" or "Этот предмет не улучшается в Прогрессии"
            end
        end
        return true, nil
    end

    local function BankItems()
        local ib, native = SS.ib, _G.PRIME_ItemBank
        if SS.bankIncomplete() then return {}, true end
        if ib.fullLoaded then return ib.items, false end
        local items, available = SS._ibGetItems()
        if not available then return items, true end
        local index = (_G.PRIME_WhereItems and _G.PRIME_WhereItems.ibg) or SS.wh.ibg
        if index and not ib.fullLoaded then
            for guid in pairs(index) do
                if not ib.byGuid[guid] and not (native and native.byGuid and native.byGuid[guid]) then
                    return items, true
                end
            end
        end
        return items, false
    end

    local function BankLink(it)
        if it._unknownSuffix or not tonumber(it.forge) then return end
        local entry = tonumber(it.entry) or AP.ExtractItemId(it.link)
        if not entry or (it.link and AP.ExtractItemId(it.link) ~= entry) then return end
        local suffix = tonumber(it.suffix)
        local field = it.link and it.link:match("item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d+)")
        if field then
            if suffix and tonumber(field) ~= suffix then return end
            return it.link
        end
        if suffix then
            return string.format("item:%d:%d:%d:%d:%d:0:%d:%d:%d", entry, it.perm or 0, it.g1 or 0,
                it.g2 or 0, it.g3 or 0, suffix, it.seed or 0, (UnitLevel and UnitLevel("player")) or 80)
        end
    end

    -- The counter and the queue must agree. Disabled equipment gets a local
    -- preview only, without warming items or constructing sortable candidates.
    local function CheckWornItem(slot, wantMax, slotLocs, out, preview)
        local link = GetInventoryItemLink("player", slot)
        local eid = link and AP.ExtractItemId(link)
        if not eid or eid <= 0 or (eid >= 1702000 and eid <= 1702999) then return end
        local name, q, ilvl, loc = ResolveItemEquipMeta(link, eid)
        if not loc or loc == "" then return eid end
        if not slotLocs[loc] or (tonumber(q) or 0) < 2 then return end
        local tier = ResolveEquipForge(slot, eid, link)
        if tier >= wantMax then return end
        if vp.running and (vp.blockedByTier[tier + 1] or vp.skip["eq:" .. slot .. ":" .. link .. ":" .. tier]) then return end
        local sfx = AP.ExtractSuffix(link)
        if not EvalItemForValdris(eid, sfx, tier, wantMax, link, loc, nil, nil, slot) then return end
        if preview then
            preview[#preview + 1] = name or ("#" .. eid)
        else
            out[#out + 1] = MakeBagCand(nil, nil, slot, link, eid, sfx, tier, q, ilvl, name)
        end
    end

    function AP:GetValdrisCandidates(maxTierOverride, sortModeOverride, excludedEquipped)
        local wantMax = maxTierOverride and math_floor(tonumber(maxTierOverride) or 3) or AP:GetValdrisMaxTier()
        if wantMax < 1 then wantMax = 1 elseif wantMax > 3 then wantMax = 3 end
        local sortMode = sortModeOverride and NormalizeValdrisSortMode(sortModeOverride) or AP:GetValdrisSort()
        local incEq = (AP:GetSetting("valdrisIncludeEquipped") == true)
        local incBank = (AP:GetSetting("valdrisIncludeBank") ~= false)
        local slotLocs = SS._ibSlotLocs or {}
        local out, totalEligible, bankIncomplete = {}, 0, false
        local seenWarm, needsWarm = 0, false

        local cursorBusy = (type(CursorHasItem) == "function" and CursorHasItem()) and true or false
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
                    -- When idle (not vp.running) with empty cursor, still count bag items temporarily held by ItemProgressItemSlot
                    if not (locked and (vp.running or cursorBusy)) then
                        local eid = AP.ExtractItemId and AP.ExtractItemId(link)
                        if eid and eid > 0 and (eid < 1702000 or eid > 1702999) then
                            local name, q, ilvl, equipLoc = ResolveItemEquipMeta(link, eid)
                            if not equipLoc or equipLoc == "" then
                                local didNeed
                                seenWarm, didNeed = TryWarmValdrisItem(eid, seenWarm, slotLocs)
                                if didNeed then needsWarm = true end
                            elseif slotLocs[equipLoc] and (tonumber(q) or 0) >= 2 then
                                local bagForge = ResolveBagForge(bag, slot, eid, link)
                                if bagForge < wantMax then
                                    local skipNow = vp.running and (vp.blockedByTier[bagForge + 1] or vp.skip[bag .. ":" .. slot .. ":" .. link .. ":" .. bagForge])
                                    if not skipNow then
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
        end

        if incBank and not (vp.running and vp.bankSpaceFull) and type(SS._ibGetItems) == "function" then
            local ibItems, incomplete = BankItems()
            bankIncomplete = incomplete
            for _, it in ipairs(ibItems) do
                if type(it) == "table" and it.guid and (it.entry or it.link) and IsIBItemFlagsEligible(it) then
                    local lk = BankLink(it)
                    if not lk then bankIncomplete = true end
                    local fTier = tonumber(it.forge) or 0
                    local ibSkipNow = vp.running and (vp.blockedByTier[fTier + 1] or vp.skip["ib:" .. it.guid .. ":" .. fTier])
                    if lk and fTier < wantMax and not ibSkipNow then
                        local eid = tonumber(it.entry) or (AP.ExtractItemId and AP.ExtractItemId(it.link))
                        if eid and eid > 0 and not IsMorKelOrNoRuleItem(eid, fTier) then
                            local name, q, ilvl, equipLoc = ResolveItemEquipMeta(lk, eid)
                            if not equipLoc or equipLoc == "" then
                                local didNeed
                                seenWarm, didNeed = TryWarmValdrisItem(eid, seenWarm, slotLocs)
                                if didNeed then needsWarm = true end
                            elseif slotLocs[equipLoc] and (tonumber(q) or 0) >= 2 then
                                local sfx = tonumber(it.suffix) or (AP.ExtractSuffix and AP.ExtractSuffix(lk)) or 0
                                if EvalItemForValdris(eid, sfx, fTier, wantMax, lk, equipLoc, nil, nil, nil, true) then
                                    totalEligible = totalEligible + 1
                                    local cand = MakeBagCand(nil, nil, nil, lk, eid, sfx, fTier, q, ilvl, name, it.guid)
                                    if not vp.skip[cand.key] and not vp.blockedByTier[fTier + 1] and (not vp.running or not vp.bankSpaceFull) then
                                        out[#out + 1] = cand
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        if (incEq or excludedEquipped) and type(GetInventoryItemLink) == "function" then
            local before = #out
            local preview = not incEq and excludedEquipped
            for _, eqDef in ipairs(EQUIP_SLOTS) do
                local missing = CheckWornItem(eqDef.id, wantMax, slotLocs, out, preview)
                if incEq and missing then
                    local didNeed
                    seenWarm, didNeed = TryWarmValdrisItem(missing, seenWarm, slotLocs)
                    if didNeed then needsWarm = true end
                end
            end
            totalEligible = totalEligible + (#out - before)
        end

        local deprio = (vp.running and type(vp.noResDeprio) == "table" and next(vp.noResDeprio) ~= nil) and vp.noResDeprio or nil
        table.sort(out, function(a, b)
            if deprio then
                local da = deprio[(a.forge + 1) .. ":" .. (a.qual or 0) .. ":" .. math_floor((a.ilvl or 0) / 15)] and 1 or 0
                local db = deprio[(b.forge + 1) .. ":" .. (b.qual or 0) .. ":" .. math_floor((b.ilvl or 0) / 15)] and 1 or 0
                if da ~= db then return da < db end
            end
            local sa = a.isBank and 2 or (a.isEquipped and 3 or 1)
            local sb = b.isBank and 2 or (b.isEquipped and 3 or 1)
            if sa ~= sb then return sa < sb end
            local cr = CompareValdrisItems(a, b, sortMode)
            if cr ~= nil then return cr end
            if (a.bag or 99) ~= (b.bag or 99) then return (a.bag or 99) < (b.bag or 99) end
            local ka = tonumber(a.slot or a.invSlot or a.ibGuid) or 0
            local kb = tonumber(b.slot or b.invSlot or b.ibGuid) or 0
            if ka ~= kb then return ka < kb end
            return tostring(a.ibGuid or a.key or "") < tostring(b.ibGuid or b.key or "")
        end)

        return out, totalEligible, needsWarm, bankIncomplete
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

        local function AddEntry(bag, slot, invSlot, slotLabel, link, forge, ibGuid, ibFlags)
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
            if isBank and not name and warmBank < 20 and SS._ibWarmCache then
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
                elseif isBank and ibFlags ~= nil and not IsIBItemFlagsEligible({ flags = ibFlags }) then
                    statusKey = "no_attune"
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
            local sortLink = (fullLink and Matches(fullLink, eid, sfx)) and fullLink or link
            local mQual, mIlvl, mCore = ResolveValdrisSortMeta(eid, sfx, sortLink, qual, ilvl)
            items[#items + 1] = {
                bag = bag,
                slot = slot,
                invSlot = invSlot,
                ibGuid = ibGuid,
                isEquipped = (invSlot ~= nil),
                isBank = isBank,
                slotLabel = slotLabel,
                link = sortLink,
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
                        local eqForge = ResolveEquipForge(eqDef.id, eid, link)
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
                        local bagForge = ResolveBagForge(bag, slot, eid, link)
                        AddEntry(bag, slot, nil, "Сумка", link, bagForge, nil)
                    end
                end
            end
        end

        if filterKind == "all" or filterKind == "bank" then
            local ibItems = BankItems()
            for _, it in ipairs(ibItems) do
                local lk = it.guid and BankLink(it)
                if lk then AddEntry(nil, nil, nil, "Банк вещей", lk, tonumber(it.forge), it.guid, it.flags) end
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
        if AP.IsInCombat() then
            return false, "В бою недоступно"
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
        if type(PickupContainerItem) == "function" then
            if IsValdrisDispTabOpen() and rawget(_G, "ItemProgressDispSlot") and type(_G.ItemProgressDispSlot_OnReceiveDrag) == "function" then
                PickupContainerItem(bag, slot)
                if type(CursorHasItem) ~= "function" or CursorHasItem() then
                    didUI = pcall(_G.ItemProgressDispSlot_OnReceiveDrag, _G.ItemProgressDispSlot) and true or false
                end
            elseif rawget(_G, "ItemProgressItemSlot") and type(_G.ItemProgressSlot_OnReceiveDrag) == "function" then
                PickupContainerItem(bag, slot)
                if type(CursorHasItem) ~= "function" or CursorHasItem() then
                    didUI = pcall(_G.ItemProgressSlot_OnReceiveDrag, _G.ItemProgressItemSlot) and true or false
                end
            end
        end
        ClearCursorSafe()

        if not didUI then
            local op = IsValdrisDispTabOpen() and "ACMSG_IPROG_DQ" or "ACMSG_IPROG_QUERY"
            local body = bag .. ":" .. slot
            if not (AP.RecentCommand and AP:RecentCommand(op, body, 0.35, link)) and not SendIProgSrv(op, body) then
                return false, "Не удалось запросить данные предмета"
            end
        end
        return true, "selected"
    end

    -- Release ItemProgressItemSlot lock if Custom_ItemProgress kept the upgraded bag slot bound
    local function ClearValdrisSlotIfLocked(force)
        if IsValdrisDispTabOpen() then return false end
        local ipSlot = rawget(_G, "ItemProgressItemSlot")
        if type(ipSlot) ~= "table" then return false end
        local clickFn = rawget(_G, "ItemProgressSlot_OnClick")
        if type(clickFn) ~= "function" and type(ipSlot.GetScript) == "function" then
            clickFn = ipSlot:GetScript("OnClick")
        end
        if type(clickFn) ~= "function" then return false end
        if not force then
            local hasItem = ipSlot.hasItem or ipSlot.item or ipSlot.bag or ipSlot.slot
            if not hasItem and ipSlot.icon and type(ipSlot.icon.GetTexture) == "function" then
                hasItem = (ipSlot.icon:GetTexture() ~= nil)
            end
            if not hasItem and type(ipSlot.GetName) == "function" then
                local nm = ipSlot:GetName()
                local texObj = nm and rawget(_G, nm .. "IconTexture")
                if texObj and type(texObj.GetTexture) == "function" then
                    hasItem = (texObj:GetTexture() ~= nil)
                end
            end
            if not hasItem then
                local ipf = rawget(_G, "ItemProgressFrame")
                if ipf and ipf.ItemName and type(ipf.ItemName.GetText) == "function" then
                    local t = ipf.ItemName:GetText()
                    hasItem = (type(t) == "string" and t ~= "")
                end
            end
            if not hasItem then return false end
        end
        pcall(clickFn, ipSlot, "RightButton")
        ClearCursorSafe()
        return true
    end

    local function TryUnlockValdrisRec(rec)
        if not rec or rec.clearedSlotLock then return false end
        rec.clearedSlotLock = true
        return ClearValdrisSlotIfLocked(true)
    end

    local function CapValdrisNextDoAt(nowTs)
        local t = nowTs or GetTime()
        if (vp.nextDoAt or 0) > (t + 5.0) then
            vp.nextDoAt = t
        end
    end

    local UNPAIRED_EQUIP_SLOTS = { [1]=true, [2]=true, [3]=true, [5]=true, [6]=true, [7]=true, [8]=true, [9]=true, [10]=true, [15]=true, [18]=true }

    function AP:PickBagItemForValdris(bag, slot)
        if HasPendingMove() then return false, "Дождитесь возврата вещей." end
        if AP.IsInCombat() then
            return false, "В бою недоступно"
        end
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
        if HasPendingMove() then return false, "Дождитесь возврата вещей." end
        if not IsValdrisFrameOpen() then
            return false, "Откройте окно улучшения (Прогрессия предметов)"
        end
        local busy, why = IsPlayerBusyCombatOrDead()
        if busy then return false, (why == "combat") and "В бою нельзя снимать вещи" or "Персонаж мертв" end
        if type(SpellIsTargeting) == "function" and SpellIsTargeting() then
            return false, "Курсор занят заклинанием"
        end
        if opts and opts.silent then
            ClearCursorSafe()
        end
        if type(CursorHasItem) == "function" and CursorHasItem() then
            return false, "Освободите курсор"
        end
        local link = (type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", invSlot)
        if not link then
            return false, "Слот пуст"
        end
        local eid = AP.ExtractItemId and AP.ExtractItemId(link)
        local okElig, eligErr = CheckValdrisEligibleEid(eid)
        if not okElig then return false, eligErr end
        if not IsValdrisDispTabOpen() and eid then
            local isRef, _, refLbl = AP:GetItemRefundRemaining(nil, nil, invSlot, link, eid)
            if isRef then
                return false, "Идет срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "") .. " - улучшение доступно после окончания таймера"
            end
        end
        if type(PickupInventoryItem) ~= "function" or type(PickupContainerItem) ~= "function" then
            return false, "API недоступен"
        end
        if type(IsInventoryItemLocked) == "function" and IsInventoryItemLocked(invSlot) then
            return false, "slot_locked"
        end
        local fb, fs = FindFreeNormalBagSlot()
        if not fb or not fs then
            AP.Chat("|cffffd200[Прогрессия]|r Нет свободного места в обычных сумках, чтобы снять " .. tostring(link))
            return false, "bag_full"
        end

        local now = GetTime()
        local eqForge = ResolveEquipForge(invSlot, eid, link)
        local beforeLinks = SnapshotBagLinks()
        vp.pauseEquipUntil = now + 12.0
        local okPickInv = pcall(PickupInventoryItem, invSlot)
        if not okPickInv or (type(CursorHasItem) == "function" and not CursorHasItem()) then
            ClearCursorSafe()
            vp.pauseEquipUntil = 0
            return false, "unequip_failed"
        end
        local okPutBag = pcall(PickupContainerItem, fb, fs)
        if not okPutBag or (type(CursorHasItem) == "function" and CursorHasItem()) then
            if type(EquipCursorItem) == "function" and not (AP.IsCombatLocked and AP.IsCombatLocked()) then
                pcall(EquipCursorItem, invSlot)
            end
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
        if Matches(curLk, eid, AP.ExtractSuffix(link)) then
            vp.pendingUnequip = nil
            vp.bagForgeSyncExpectedAt = now + 0.16
            RememberBagTier(fb, fs, curLk, eqForge)
            if not vp.running then
                SelectBagSlotInValdris(fb, fs)
            end
            if not silent and DEFAULT_CHAT_FRAME then
                AP.Chat("|cff38bdf8[Прогрессия]|r Снято в сумку и выбрано: " .. tostring(link))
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
            sfx = (AP.ExtractSuffix and AP.ExtractSuffix(link)) or 0,
            forge = eqForge,
            beforeLinks = beforeLinks,
            at = now,
            silent = silent,
            onReady = onReady,
        }
        vpDrv:Show()
        return true, "waiting_bag", fb, fs
    end

    local function ConfirmValdrisEquipBind(fallbackSlot)
        local confirmed = false
        local pendingSlot = vp._pendingBindSlot
        if _G.StaticPopupDialogs then
            for i = 1, (_G.STATICPOPUP_NUMDIALOGS or 4) do
                local d = _G["StaticPopup" .. i]
                if d and type(d.IsShown) == "function" and d:IsShown()
                   and (d.which == "EQUIP_BIND" or d.which == "AUTOEQUIP_BIND") then
                    if pendingSlot == nil and d.data ~= nil then
                        pendingSlot = tonumber(d.data)
                    end
                    local okb = _G["StaticPopup" .. i .. "Button1"]
                    if okb and type(okb.Click) == "function" then
                        pcall(okb.Click, okb)
                        confirmed = true
                    elseif type(_G.EquipPendingItem) == "function" then
                        pcall(_G.EquipPendingItem, pendingSlot or fallbackSlot)
                        if type(d.Hide) == "function" then pcall(d.Hide, d) end
                        confirmed = true
                    end
                end
            end
        end
        local stillOnCursor = (type(CursorHasItem) == "function" and CursorHasItem()) and true or false
        if pendingSlot ~= nil and ((not confirmed) or stillOnCursor) and type(_G.EquipPendingItem) == "function" then
            pcall(_G.EquipPendingItem, pendingSlot)
            confirmed = true
            if type(_G.StaticPopup_Hide) == "function" then
                pcall(_G.StaticPopup_Hide, "EQUIP_BIND")
                pcall(_G.StaticPopup_Hide, "AUTOEQUIP_BIND")
            end
        end
        vp._pendingBindSlot = nil
        return confirmed
    end

    local function IsSafeForEquipByName()
        if AP.IsCombatLocked and AP.IsCombatLocked() then return false end
        if (_G.MerchantFrame and _G.MerchantFrame:IsShown())
           or (_G.SendMailFrame and _G.SendMailFrame:IsShown())
           or (_G.TradeFrame and _G.TradeFrame:IsShown())
           or (_G.AuctionFrame and _G.AuctionFrame:IsShown())
           or (_G.BankFrame and _G.BankFrame:IsShown())
           or (_G.GuildBankFrame and _G.GuildBankFrame:IsShown()) then
            return false
        end
        return true
    end

    local function OnlyCopyInBags(entry)
        local found = false
        for b = 0, 4 do
            for s = 1, GetContainerNumSlots(b) or 0 do
                if AP.ExtractItemId(GetContainerItemLink(b, s)) == entry then
                    if found then return false end
                    found = true
                end
            end
        end
        return found
    end

    local function FinishEquip(r, now)
        local link = GetInventoryItemLink and GetInventoryItemLink("player", r.invSlot)
        if not link then return false end
        if Matches(link, r.entry, r.sfx) then
            if r.knownForge then
                AP.forgeEquip, AP.forgeEquipEid = AP.forgeEquip or {}, AP.forgeEquipEid or {}
                AP.forgeEquipSuffix = AP.forgeEquipSuffix or {}
                AP.forgeEquip[r.invSlot], AP.forgeEquipEid[r.invSlot] = r.knownForge, r.entry
                AP.forgeEquipSuffix[r.invSlot] = AP.ExtractSuffix(link)
            end
        else
            AP.Chat("|cffffd200[Прогрессия]|r Ячейку заняла другая вещь. Проверьте сумки.")
        end
        vp.activeEquippedRestore = nil
        vp.lastRestoreTryAt, vp._pendingBindSlot, vp.nextSwapAt = 0, nil, now + 0.12
        return true
    end

    local function RestoreActiveEquippedItem()
        local r = vp.activeEquippedRestore
        if not r then return false end
        local now = GetTime()
        local busy = IsPlayerBusyCombatOrDead()
        if busy or (type(CursorHasItem) == "function" and CursorHasItem()) then return false end
        if (type(UnitCastingInfo) == "function" and UnitCastingInfo("player"))
           or (type(UnitChannelInfo) == "function" and UnitChannelInfo("player"))
           or (type(UnitOnTaxi) == "function" and UnitOnTaxi("player"))
           or (type(SpellIsTargeting) == "function" and SpellIsTargeting()) then
            return false
        end
        if FinishEquip(r, now) then return false end
        if r.readyAt and now < r.readyAt then
            return false
        end
        if r.equipConfirmAt then
            if (not r.asyncBindConfirmed) and ConfirmValdrisEquipBind(r.invSlot) then
                r.asyncBindConfirmed = true
                r.equipConfirmAt = now
                return false
            end
            if (now - r.equipConfirmAt) < 0.45 then
                r.confirmWaiting = true
                return false
            end
            r.equipConfirmAt = nil
            r.confirmWaiting = nil
            r.asyncBindConfirmed = nil
        end
        local function finishRestoreFailure(reasonTag, forceGiveUp)
            ClearCursorSafe()
            vp._pendingBindSlot = nil
            if forceGiveUp or (r.restoreTries or 0) >= 12 or (r.startedAt and (now - r.startedAt) > 4.0) then
                vp.activeEquippedRestore = nil
                vp.lastRestoreTryAt = 0
                local detail = (r.lastUiErr and r.lastUiErr ~= "") and (" (" .. tostring(r.lastUiErr) .. ")") or (reasonTag or " (не наделось в слот)")
                if DEFAULT_CHAT_FRAME then
                    AP.Chat("|cffffb020[Прогрессия]|r Не удалось надеть обратно " .. tostring(r.entry or "вещь") .. detail .. " - оставлена в сумке.")
                end
            end
            return false
        end
        if (r.restoreTries or 0) >= 12 or (r.startedAt and (now - r.startedAt) > 4.0) then
            return finishRestoreFailure(" (не подтвердилось надевание)", true)
        end
        local minGap = ((r.restoreTries or 0) > 0) and 0.25 or (vp.running and 0.12 or 0.20)
        if (now - (vp.lastRestoreTryAt or 0)) < minGap then
            return false
        end
        if type(PickupContainerItem) ~= "function" or type(EquipCursorItem) ~= "function" then return false end

        local bestB, bestS = r.bag, r.slot
        local bestLk = bestB and bestS and GetContainerItemLink(bestB, bestS)
        if Matches(bestLk, r.entry, r.sfx) and (not r.link or r.link == bestLk) then
            local bestF = ResolveBagForge(bestB, bestS, r.entry, bestLk)
            r.missingSince = nil
            r.startedAt = r.startedAt or now
            local slotLocked = IsBagSlotLocked(bestB, bestS)
            if slotLocked and TryUnlockValdrisRec(r) then
                slotLocked = IsBagSlotLocked(bestB, bestS)
            end
            local eqSlotLocked = (type(IsInventoryItemLocked) == "function" and IsInventoryItemLocked(r.invSlot)) and true or false
            if slotLocked or eqSlotLocked then
                r.lockedRestoreWait = true
                vp.lastRestoreTryAt = now
                if (now - (r.startedAt or now)) > 4.0 then
                    return finishRestoreFailure(" (слот заблокирован)", true)
                end
                return false
            end
            r.lockedRestoreWait = nil
            vp.lastRestoreTryAt = now
            r.restoreTries = (r.restoreTries or 0) + 1
            vp.pauseEquipUntil = now + 4.0
            vp._pendingBindSlot = nil
            r.lastUiErr = nil
            r.fatalUiErr = nil
            local okPickBag = pcall(PickupContainerItem, bestB, bestS)
            if (not okPickBag or (type(CursorHasItem) == "function" and not CursorHasItem())) and TryUnlockValdrisRec(r) then
                okPickBag = pcall(PickupContainerItem, bestB, bestS)
            end
            if not okPickBag or (type(CursorHasItem) == "function" and not CursorHasItem()) then
                return finishRestoreFailure(" (не взялось из сумки)")
            end
            if AP.IsCombatLocked and AP.IsCombatLocked() then
                ClearCursorSafe()
                return false
            end
            vp._restoringEquip = true
            local eqOk = pcall(EquipCursorItem, r.invSlot)
            if ConfirmValdrisEquipBind(r.invSlot) and (type(CursorHasItem) ~= "function" or not CursorHasItem()) then
                eqOk = true
            end
            if ((not eqOk) or (type(CursorHasItem) == "function" and CursorHasItem()))
               and type(PickupInventoryItem) == "function"
               and not (type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", r.invSlot)) then
                pcall(PickupInventoryItem, r.invSlot)
                ConfirmValdrisEquipBind(r.invSlot)
                if type(CursorHasItem) ~= "function" or not CursorHasItem() then
                    eqOk = true
                end
            end
            if ((not eqOk) or (type(CursorHasItem) == "function" and CursorHasItem()))
               and UNPAIRED_EQUIP_SLOTS[r.invSlot]
               and type(_G.AutoEquipCursorItem) == "function"
               and not (type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", r.invSlot)) then
                pcall(_G.AutoEquipCursorItem)
                ConfirmValdrisEquipBind(r.invSlot)
                if type(CursorHasItem) ~= "function" or not CursorHasItem() then
                    eqOk = true
                end
            end
            if ((not eqOk) or (type(CursorHasItem) == "function" and CursorHasItem()))
               and (not r.fatalUiErr)
               and (r.restoreTries or 0) >= 2
               and OnlyCopyInBags(r.entry)
               and bestLk
               and type(_G.EquipItemByName) == "function"
               and IsSafeForEquipByName() then
                ClearCursorSafe()
                pcall(_G.EquipItemByName, bestLk, r.invSlot)
                ConfirmValdrisEquipBind(r.invSlot)
                if (not r.fatalUiErr) and (type(CursorHasItem) ~= "function" or not CursorHasItem()) then
                    eqOk = true
                end
            end
            vp._restoringEquip = false
            if r.fatalUiErr then
                return finishRestoreFailure(" (не наделось в слот)", true)
            end
            if (not eqOk) or (type(CursorHasItem) == "function" and CursorHasItem()) then
                return finishRestoreFailure(" (не наделось в слот)")
            end
            ClearCursorSafe()
            vp.lastRestoreBag, vp.lastRestoreSlot, vp.lastRestoreAt = bestB, bestS, now
            r.knownForge = r.knownForge or bestF
            if not FinishEquip(r, now) then
                r.equipConfirmAt, r.confirmWaiting = now, true
            end
            return true
        end
        if not vp.pendingRelocate and not vp.deferredDo then
            if r.upgradedAt and (now - r.upgradedAt) < 0.35 then
                return false
            end
            vp.activeEquippedRestore = nil
            vp.lastRestoreTryAt = 0
            vp._pendingBindSlot = nil
        end
        return false
    end

    local function CheckPendingUnequip()
        local u = vp.pendingUnequip
        if not u then return false end
        local now = GetTime()
        if (now - (u.at or 0)) > 2.2 then
            vp.pendingUnequip = nil
            vp.unequipRetries = vp.unequipRetries or {}
            local rKey = u.invSlot or 0
            local tries = (vp.unequipRetries[rKey] or 0) + 1
            vp.unequipRetries[rKey] = tries
            if tries >= 2 then
                vp.unequipRetries[rKey] = nil
                if vp.skip and u.invSlot and u.link then
                    vp.skip["eq:" .. u.invSlot .. ":" .. u.link .. ":" .. (tonumber(u.forge) or 0)] = "unequip_timeout"
                end
                MarkValdrisSkipItem(u.eid, u.sfx, u.forge, "unequip_timeout")
            end
            if vp.running then AP:ScheduleValdrisStep(0.05) end
            return false
        end
        local ab, as
        local lk = (type(GetContainerItemLink) == "function") and GetContainerItemLink(u.bag, u.slot)
        if Matches(lk, u.eid, u.sfx) then
            ab, as = u.bag, u.slot
        elseif u.link and type(GetContainerItemLink) == "function" then
            for b = 0, 4 do
                local nS = (type(GetContainerNumSlots) == "function" and GetContainerNumSlots(b)) or 0
                for s = 1, nS do
                    local cl = GetContainerItemLink(b, s)
                    if cl == u.link and (not u.beforeLinks or u.beforeLinks[b * 100 + s] ~= cl) then
                        ab, as = b, s
                        break
                    end
                end
                if ab then break end
            end
        end
        if ab and as then
            vp.pendingUnequip = nil
            vp.bagForgeSyncExpectedAt = now + 0.16
            if vp.unequipRetries and u.invSlot then vp.unequipRetries[u.invSlot] = nil end
            if u.forge ~= nil then RememberBagTier(ab, as, u.link, u.forge) end
            if not vp.running then
                SelectBagSlotInValdris(ab, as)
            end
            if not u.silent and DEFAULT_CHAT_FRAME then
                AP.Chat("|cff38bdf8[Прогрессия]|r Снято в сумку и выбрано: " .. tostring(u.link))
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
            vp.bankTakeRetries = vp.bankTakeRetries or {}
            local rKey = bt.guid or bt.entry or 0
            local tries = (vp.bankTakeRetries[rKey] or 0) + 1
            vp.bankTakeRetries[rKey] = tries
            if tries >= 2 then
                vp.bankTakeRetries[rKey] = nil
                if bt.guid and vp.skip then
                    vp.skip["ib:" .. bt.guid .. ":" .. (tonumber(bt.forge) or 0)] = "bank_take_timeout"
                end
                MarkValdrisSkipItem(bt.entry, bt.sfx, bt.forge, "bank_take_timeout")
            end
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
                    if Matches(lk, bt.entry, bt.sfx) then
                        if ab then return false end -- two new identical variants, no reliable identity
                        ab, as, alk = b, s, lk
                    end
                end
            end
        end
        if ab and as then
            vp.pendingBankTake = nil
            vp.bagForgeSyncExpectedAt = now + 0.16
            if vp.bankTakeRetries then vp.bankTakeRetries[bt.guid or bt.entry or 0] = nil end
            RememberBagTier(ab, as, alk, bt.forge)
            if not vp.running then
                SelectBagSlotInValdris(ab, as)
            end
            if not bt.silent and DEFAULT_CHAT_FRAME then
                AP.Chat("|cff38bdf8[Прогрессия]|r Забрано из Банка вещей и выбрано: " .. tostring(alk or bt.link))
            end
            if bt.onReady then pcall(bt.onReady, ab, as, bt.entry, alk or bt.link) end
            return true
        end
        return false
    end

    local function ReturnActiveBankItem()
        local br = vp.activeBankReturn
        if not br then return false end
        if SS.bankIncomplete() then
            vp.activeBankReturn = nil
            AP.Chat("|cffffd200[Прогрессия]|r Банк загружен не полностью. Проверьте вещь в сумке.")
            return false
        end
        local busy = IsPlayerBusyCombatOrDead()
        if busy or type(SS._ibSendAddon) ~= "function" then return false end
        if type(GetContainerNumSlots) ~= "function" or type(GetContainerItemLink) ~= "function" then return false end
        local b, s = br.bag, br.slot
        local lk = b and s and GetContainerItemLink(b, s)
        if not Matches(lk, br.entry, br.sfx) or (br.link and br.link ~= lk) then
            if not vp.pendingRelocate and not vp.deferredDo then
                AP.Chat("|cffffd200[Прогрессия]|r Вещь в сумке сменилась. Возврат в банк отменён.")
                vp.activeBankReturn = nil
            end
            return false
        end
        local srvBag = (b == 0) and 255 or (18 + b)
        local srvSlot = (b == 0) and (22 + s) or (s - 1)
        local nowT = GetTime()
        br.startedAt = br.startedAt or nowT
        br.returnTries = (br.returnTries or 0) + 1
        if SS._ibSendAddon("ACMSG_IB_PUT", srvBag .. ":" .. srvSlot) then
            vp.lastIbSendAt = nowT
            vp.activeBankReturn = nil
            vp.pendingBankReturn = { bag = b, slot = s, entry = br.entry, sfx = br.sfx, link = lk, retries = br.retries or 0, at = nowT }
            return true
        end
        if (br.returnTries or 0) >= 5 or (nowT - (br.startedAt or nowT)) > 4.0 then
            vp.activeBankReturn = nil
        end
        return false
    end

    local function CheckPendingBankReturn()
        local pr = vp.pendingBankReturn
        if not pr then return false end
        local now = GetTime()
        local lk = (type(GetContainerItemLink) == "function") and GetContainerItemLink(pr.bag, pr.slot)
        if not Matches(lk, pr.entry, pr.sfx) or (pr.link and pr.link ~= lk) then
            vp.pendingBankReturn = nil
            vp.bagForgeSyncExpectedAt = now + 0.16
            return true
        end
        if (now - (pr.at or 0)) > 1.5 then
            vp.pendingBankReturn = nil
            if (pr.retries or 0) < 2 and lk then
                vp.activeBankReturn = {
                    entry = pr.entry,
                    sfx = pr.sfx or 0,
                    bag = pr.bag,
                    slot = pr.slot,
                    link = lk,
                    retries = (pr.retries or 0) + 1,
                }
                vp.lastIbSendAt = now
                if vp.running then AP:ScheduleValdrisStep(VALDRIS_WHISP_GAP) end
            end
            return false
        end
        return false
    end

    function AP:PickBankItemForValdris(guid, link, forge, opts)
        if HasPendingMove() then return false, "Дождитесь возврата вещей." end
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
        local okElig, eligErr = CheckValdrisEligibleEid(eid)
        if not okElig then return false, eligErr end
        if vp.pendingBankTake and (GetTime() - (vp.pendingBankTake.at or 0)) <= 3.2 then
            return false, "Ожидается забор вещи из Банка вещей"
        end
        local fb, fs = FindFreeNormalBagSlot()
        if not fb or not fs then
            AP.Chat("|cffffd200[Прогрессия]|r Нет свободного места в обычных сумках, чтобы забрать вещь из Банка вещей.")
            return false, "bag_full"
        end
        local beforeLinks = SnapshotBagLinks()
        vp.pauseEquipUntil = GetTime() + 12.0
        vp.pendingBankTake = {
            guid = guid,
            entry = eid,
            sfx = (AP.ExtractSuffix and AP.ExtractSuffix(link)) or 0,
            forge = tonumber(forge) or 0,
            link = link,
            beforeLinks = beforeLinks,
            at = GetTime(),
            silent = opts and opts.silent,
            onReady = opts and opts.onReady,
        }
        if not SS.takeForValdris(vp.pendingBankTake) then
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
        local expired = now - (pr.at or 0) >= 2.5
        if pr.retryAt and now < pr.retryAt and not expired then return false end
        pr.retryAt = now + 0.10
        if type(GetContainerItemLink) ~= "function" then return false end
        -- RESULT echoes the source slot. The new copy can be in another bag.
        -- Never take an untouched duplicate or choose between two new copies.
        local fb, fs, flk
        for b = 0, 4 do
            for s = 1, GetContainerNumSlots(b) or 0 do
                local link = GetContainerItemLink(b, s)
                if Matches(link, pr.entry, pr.sfx) and (not pr.beforeLinks or pr.beforeLinks[b * 100 + s] ~= link) then
                    if fb then
                        fb, fs, flk = nil, nil, nil
                        pr.ambiguous = true
                        break
                    end
                    fb, fs, flk = b, s, link
                end
            end
        end
        local inPlace = pr.fromBag and AP.forgeBag and AP.forgeBag[pr.fromBag]
            and AP.forgeBag[pr.fromBag][pr.fromSlot] == pr.to
        local returning = vp.activeBankReturn or vp.activeEquippedRestore
        if not fb and pr.fromBag and pr.fromSlot and (not pr.beforeLinks or inPlace or expired
            or (not returning and (pr.echoedSource or now - pr.at >= 0.25))) then
            local link = GetContainerItemLink(pr.fromBag, pr.fromSlot)
            if Matches(link, pr.entry, pr.sfx) then fb, fs, flk = pr.fromBag, pr.fromSlot, link end
        end
        if pr.ambiguous or (expired and not fb) then
            vp.pendingRelocate, vp.activeBankReturn, vp.activeEquippedRestore = nil, nil, nil
            AP:StopValdrisAutoUpgrade("Не удалось определить ячейку после ковки. Проверьте сумки.")
            return false
        end
        if fb then
            RememberBagTier(fb, fs, flk, pr.to)
            vp.recentUpgradedSlot = vp.recentUpgradedSlot or {}
            vp.recentUpgradedSlot[fb .. ":" .. fs] = { eid = pr.entry, sfx = pr.sfx, tier = pr.to, untilAt = now + 2.0 }
            if vp.activeEquippedRestore and Matches(flk, vp.activeEquippedRestore.entry, vp.activeEquippedRestore.sfx) then
                vp.activeEquippedRestore.bag = fb
                vp.activeEquippedRestore.slot = fs
                vp.activeEquippedRestore.link = flk
                vp.activeEquippedRestore.knownForge = pr.to
                vp.activeEquippedRestore.upgradedAt = now
                vp.activeEquippedRestore.readyAt = now + 0.08
                vp.activeEquippedRestore.missingSince = nil
            end
            if vp.activeBankReturn and Matches(flk, vp.activeBankReturn.entry, vp.activeBankReturn.sfx) then
                vp.activeBankReturn.guid = pr.newGuid
                vp.activeBankReturn.bag = fb
                vp.activeBankReturn.slot = fs
                vp.activeBankReturn.link = flk
            end
            if type(SS._ibClearCaches) == "function" then SS._ibClearCaches(true) end
            vp.pendingRelocate = nil
            vp.bagForgeSyncExpectedAt = pr.at + 0.16
            return true
        end
        return false
    end

    function AP:GetValdrisUpgradeSummary(fastOnly)
        local excluded = {}
        local preview = not fastOnly and not vp.running and not vp.batch and excluded or nil
        local cands, totalEligible, needsWarm, incomplete = AP:GetValdrisCandidates(nil, nil, preview)
        local bagCnt, bankCnt, eqCnt = 0, 0, 0
        for i = 1, #cands do
            local c = cands[i]
            if c.isBank then bankCnt = bankCnt + 1
            elseif c.isEquipped then eqCnt = eqCnt + 1
            else bagCnt = bagCnt + 1 end
        end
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
            bagCount = bagCnt,
            bankCount = bankCnt,
            bankIncomplete = incomplete,
            equipCount = eqCnt,
            excludedEquipped = excluded,
            needsWarm = needsWarm == true,
            doneCount = vp.doneCount or 0,
            lastName = vp.lastName,
            lastError = vp.lastError,
            nextCand = cands[1],
        }
    end

    local function WornHint(items)
        if not items or #items == 0 then return end
        local n = #items
        local noun = n == 1 and "вещь" or (n < 5 and "вещи" or "вещей")
        return "Отметьте «Надетые», чтобы добавить в очередь " .. n .. " " .. noun .. " с персонажа."
    end

    local function ShowWornPreview(items)
        local hint = WornHint(items)
        if not hint then return end
        GameTooltip:AddLine(hint, 1, 0.82, 0.25, true)
        for i = 1, math.min(5, #items) do
            GameTooltip:AddLine(items[i], 0.8, 0.9, 1, true)
        end
        if #items > 5 then GameTooltip:AddLine("И ещё " .. (#items - 5), 0.8, 0.9, 1) end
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
        if wait > 0.05 then
            vpBar.goBtn.label:SetText(string.format("Стоп %.1fс (%d)", wait, vp.doneCount or 0))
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
        local sum = (not vp.running and not vp.batch) and AP:GetValdrisUpgradeSummary(false) or nil
        local maxT = (sum and sum.maxTier) or AP:GetValdrisMaxTier() or 3
        if vpBar.pickBtn then
            local lp = vp.lastPicked
            local curLk = (lp and lp.bag and lp.slot and type(GetContainerItemLink) == "function")
                and GetContainerItemLink(lp.bag, lp.slot) or nil
            if lp and curLk == lp.link then
                local lpEid = AP.ExtractItemId and AP.ExtractItemId(curLk)
                local lpForge = ResolveBagForge(lp.bag, lp.slot, lpEid, lp.link)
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
            local items = sum and sum.excludedEquipped
            vpBar.incEqChk.preview = items
            local label = "Надетые"
            if items and #items > 0 then
                label = "|cffffd200Надетые (+" .. #items .. ")|r"
            elseif sum and eqOn then
                label = "Надетые (" .. sum.equipCount .. ")"
            end
            vpBar.incEqChk.label:SetText(label)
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
            if vp.batch then
                PS.PaintBtn(vpBar.goBtn, "dark")
                vpBar.goBtn.label:SetText(vp.batch.settle and "Возврат..." or "Ковка...")
            elseif vp.running then
                RefreshValdrisRunningBtn()
            else
                local cnt = (sum and sum.totalEligible) or 0
                PS.PaintBtn(vpBar.goBtn, cnt > 0 and "green" or "dark")
                vpBar.goBtn.label:SetText("Улучшать (" .. cnt .. ")")
            end
        end
        if sum and sum.needsWarm and not vp.running and AP.After and not vp.barWarmScheduled and (vp.barWarmCount or 0) < 10 then
            vp.barWarmScheduled = true
            vp.barWarmCount = (vp.barWarmCount or 0) + 1
            AP.After(0.55, function()
                vp.barWarmScheduled = false
                if IsValdrisFrameOpen() and not vp.running then RefreshValdrisBar() end
            end, "ap_vp_bar_warm")
        end
        return sum
    end

    function AP:StopValdrisAutoUpgrade(why)
        local wasRunning = vp.running == true
        vp.running = false
        vp.pending = false
        vp.bankSpaceFull = false
        ReleaseValdrisWhisperHold()
        vp.inFlightQuery = nil
        local hasDeferredRestore = (vp.activeEquippedRestore ~= nil) or (vp.activeBankReturn ~= nil)
        if vp.inFlightDo then
            vp.deferredDo = vp.inFlightDo
            vp.inFlightDo = nil
        end
        if not hasDeferredRestore then
            vp.pendingRelocate = nil
        elseif vp.pendingRelocate then
            ResolvePendingRelocate()
        end
        if why ~= "combat" and why ~= "dead" and not vp.pendingRelocate and not vp.deferredDo then
            RestoreActiveEquippedItem()
            ReturnActiveBankItem()
        end
        if AP.HasValdrisPendingOps(vp) then
            vpDrv:Show()
        else
            vpDrv:Hide()
        end
        local sum = RefreshValdrisBar()
        if wasRunning and DEFAULT_CHAT_FRAME and why then
            local hint = sum and WornHint(sum.excludedEquipped)
            if why == "empty" then
                AP.Chat("|cffffd200[Прогрессия]|r " .. (hint or "Нет вещей, готовых к улучшению."))
            elseif why == "done" then
                local noResN = vp.noResSkippedCount or 0
                if noResN > 0 then
                    AP.Chat(string.format("|cff40ff40[Прогрессия]|r Готово! Улучшено предметов: %d (пропущено без ресурсов: %d).", vp.doneCount or 0, noResN))
                else
                    AP.Chat(string.format("|cff40ff40[Прогрессия]|r Готово! Улучшено предметов: %d.", vp.doneCount or 0))
                end
                if hint then AP.Chat("|cffffd200[Прогрессия]|r " .. hint) end
            elseif why == "combat" then
                AP.Chat("|cffffd200[Прогрессия]|r Автоулучшение остановлено (вход в бой).")
            elseif why == "user" then
                AP.Chat(string.format("|cff38bdf8[Прогрессия]|r Автоулучшение остановлено (улучшено: %d).", vp.doneCount or 0))
            elseif why ~= "closed" then
                AP.Chat("|cffffd200[Прогрессия]|r Остановлено: " .. tostring(why))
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
            if not AP.HasValdrisPendingOps(vp) then
                vpDrv:Hide()
            end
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

    local function IsActiveBagItemLocked(rec)
        local link = GetContainerItemLink(rec.bag, rec.slot)
        return Matches(link, rec.entry, rec.sfx) and IsBagSlotLocked(rec.bag, rec.slot)
    end

    function AP:RunValdrisStep()
        if not vp.running then return false, "stopped" end
        if SS.ib.incomplete and AP:GetSetting("valdrisIncludeBank") ~= false then
            AP:StopValdrisAutoUpgrade("Откройте Банк вещей и дождитесь полного списка.")
            return false, "bank_incomplete"
        end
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
        if vp.pendingRelocate and not ResolvePendingRelocate() then
            AP:ScheduleValdrisStep(0.04)
            return false, "relocating"
        end

        local now = GetTime()
        RefreshValdrisWhisperHold(now)
        if vp.inFlightDo then
            if (now - (vp.inFlightDo.at or 0)) < 4.0 then
                AP:ScheduleValdrisStep(0.15)
                return false, "in_flight_do"
            end
            -- DO already spends dust. A lost reply is not permission to
            -- start another upgrade, and a late reply still owns the return.
            AP:StopValdrisAutoUpgrade("Жду подтверждение ковки. Не повторяю списание пыли.")
            return false, "do_timeout"
        end
        if vp.inFlightQuery then
            local qPrevTries = (vp.queryTimeouts and vp.queryTimeouts[vp.inFlightQuery.key]) or 0
            local qLimit = (qPrevTries == 0) and 0.75 or 2.0
            if (now - (vp.inFlightQuery.at or 0)) < qLimit then
                AP:ScheduleValdrisStep(0.10)
                return false, "in_flight_query"
            end
            local qTimed = vp.inFlightQuery
            vp.inFlightQuery = nil
            vp.queryTimeouts = vp.queryTimeouts or {}
            local qTries = qPrevTries + 1
            vp.queryTimeouts[qTimed.key] = qTries
            if qTries < 2 then
                local retryWait = math_max(VALDRIS_WHISP_GAP, GetValdrisWhisperWait(now))
                AP:ScheduleValdrisStep(retryWait)
                return false, "query_retry"
            end
            vp.skip[qTimed.key] = "q_timeout"
            MarkValdrisSkipItem(qTimed.entry, qTimed.sfx, qTimed.forge, "q_timeout")
            vp.consecQueryTimeouts = (vp.consecQueryTimeouts or 0) + 1
            if DEFAULT_CHAT_FRAME then
                AP.Chat("|cffff8040[Прогрессия]|r Пропуск " .. tostring(qTimed.link or qTimed.entry) .. ": сервер не ответил на проверку.")
            end
            if vp.consecQueryTimeouts == 2 and GetValdrisWhisperWait(now) <= 0 then
                vp.lastSyncAt = now
                SendIProgSrv("ACMSG_IPROG_SYNC", "")
            elseif vp.consecQueryTimeouts >= 3 then
                AP:StopValdrisAutoUpgrade("Сервер не отвечает на запросы Валдриса - переоткройте окно у НПС")
                return false, "query_storm_stop"
            end
        end

        -- Share a pending native read. Request IB_OPEN only once per run,
        -- never from the picker, a rescan or a tooltip.
        if vp.bankWaitUntil and AP:GetSetting("valdrisIncludeBank") ~= false and (not SS.ib.fullLoaded or SS.ib.loadingAt) then
            if now < vp.bankWaitUntil then
                AP:ScheduleValdrisStep(0.20)
                return true, "bank_loading"
            end
            AP:StopValdrisAutoUpgrade("Банк не загрузился. Откройте Банк вещей и повторите ковку.")
            return false, "bank_incomplete"
        end
        vp.bankWaitUntil = nil
        local cands, _, needsWarm, incomplete = AP:GetValdrisCandidates()
        if incomplete and not vp.bankRequested and not vp.activeEquippedRestore and not vp.activeBankReturn then
            local native = _G.PRIME_ItemBank
            local last = AP:GetLastReadAt("ACMSG_IB_OPEN", "")
            local loading = (SS.ib.loadingAt and now - SS.ib.loadingAt < 5)
                or (native and native.loading and not SS.ib.loadingAt) or (last and now - last < 1)
            local gap = GetValdrisWhisperWait(now)
            if not loading and gap > 0 then
                AP:ScheduleValdrisStep(gap)
                return true, "ib_throttle"
            end
            vp.bankRequested = true
            vp.bankWaitUntil = now + 5
            if not loading then AP:OpenItemBank() end
            AP.Chat("|cff38bdf8[Прогрессия]|r Жду список вещей с метками из банка.")
            AP:ScheduleValdrisStep(0.20)
            return true, "bank_loading"
        end
        local cand = cands[1]
        -- Finish remaining tiers on the currently active unequipped/bank-taken item before switching to another item
        local function findActiveBagCand(rec)
            for _, c in ipairs(cands) do
                if c.bag == rec.bag and c.slot == rec.slot and c.eid == rec.entry and c.sfx == rec.sfx
                    and (not rec.link or c.link == rec.link) then return c end
            end
        end
        if vp.activeEquippedRestore then
            local ar = vp.activeEquippedRestore
            local activeCand = findActiveBagCand(ar)
            if activeCand then
                ar.lockWaitAt = nil
                ar.startedAt = nil
                ar.bag, ar.slot = activeCand.bag, activeCand.slot
                cand = activeCand
            else
                ar.lockWaitAt = nil
                RestoreActiveEquippedItem()
                if vp.activeEquippedRestore then
                    local waitReady = (ar.readyAt and ar.readyAt > now) and (ar.readyAt - now + 0.01) or 0
                    local retryDelay = (waitReady > 0) and math_max(0.04, waitReady)
                        or (ar.confirmWaiting and 0.05)
                        or ((ar.lockedRestoreWait or (ar.restoreTries or 0) <= 2) and 0.08 or 0.15)
                    AP:ScheduleValdrisStep(retryDelay)
                    return false, ar.lockedRestoreWait and "active_slot_locked" or "restoring_equip"
                end
                cands, _, needsWarm = AP:GetValdrisCandidates()
                cand = cands[1]
            end
        end
        if vp.activeBankReturn then
            local br = vp.activeBankReturn
            local activeCand = findActiveBagCand(br)
            if activeCand then
                br.lockWaitAt = nil
                br.bag, br.slot = activeCand.bag, activeCand.slot
                cand = activeCand
            else
                if IsActiveBagItemLocked(br) then
                    TryUnlockValdrisRec(br)
                    if IsActiveBagItemLocked(br) then
                        br.lockWaitAt = br.lockWaitAt or now
                        if (now - br.lockWaitAt) < 1.2 then
                            AP:ScheduleValdrisStep(0.06)
                            return false, "active_slot_locked"
                        end
                    end
                end
                br.lockWaitAt = nil
                local ibGap = GetValdrisWhisperWait(now)
                if ibGap > 0 then
                    AP:ScheduleValdrisStep(math_max(0.02, ibGap))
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
            if (vp.endUnlockRetries or 0) < 5 and type(GetContainerNumSlots) == "function" then
                local anyLockedBag = false
                for b = 0, 4 do
                    local nS = GetContainerNumSlots(b) or 0
                    for s = 1, nS do
                        if IsBagSlotLocked(b, s) then
                            anyLockedBag = true
                            break
                        end
                    end
                    if anyLockedBag then break end
                end
                if anyLockedBag then
                    vp.endUnlockRetries = (vp.endUnlockRetries or 0) + 1
                    if vp.endUnlockRetries == 1 or vp.endUnlockRetries == 3 then
                        ClearValdrisSlotIfLocked(true)
                    end
                    AP:ScheduleValdrisStep(0.12)
                    return true, "unlock_retry"
                end
            end
            if needsWarm and (vp.warmRetries or 0) < 10 then
                vp.warmRetries = (vp.warmRetries or 0) + 1
                if vp.warmRetries == 1 and DEFAULT_CHAT_FRAME then
                    AP.Chat("|cff38bdf8[Прогрессия]|r Загрузка кэша предметов...")
                end
                AP:ScheduleValdrisStep(0.35)
                RefreshValdrisRunningBtn()
                return true, "warming"
            end
            local stopMsg = ((vp.doneCount or 0) > 0) and "done"
                or (((vp.noResSkippedCount or 0) > 0) and ("Не хватает ресурсов (" .. vp.noResSkippedCount .. " пропущено)") or "empty")
            AP:StopValdrisAutoUpgrade(stopMsg)
            return false, "done"
        end
        vp.warmRetries = 0
        vp.endUnlockRetries = 0

        if cand.isBank or cand.isEquipped then
            local swapKey = (cand.eid or 0) .. ":" .. (cand.sfx or 0)
            vp.swapAttempts = vp.swapAttempts or {}
            if (vp.swapAttempts[swapKey] or 0) >= 2 then
                vp.skip[cand.key] = "swap_loop"
                MarkValdrisSkipAnyTier(cand.eid, cand.sfx, "swap_loop")
                AP.Chat("|cffff8040[Прогрессия]|r Пропуск " .. tostring(cand.link or cand.name or cand.eid) .. ": не удалось улучшить после перекладки.")
                AP:ScheduleValdrisStep(0.01)
                return false, "swap_loop"
            end
        end

        if cand.isBank then
            local ibGap = GetValdrisWhisperWait(now)
            if ibGap > 0 then
                AP:ScheduleValdrisStep(math_max(0.02, ibGap))
                return false, "ib_throttle"
            end
            local okBk, resBk = AP:PickBankItemForValdris(cand.ibGuid, cand.link, cand.forge, {
                silent = true,
                keepPicker = true,
                onReady = function(ab, as, eid, deliveredLink)
                    vp.activeBankReturn = { entry = eid, sfx = cand.sfx or 0, bag = ab, slot = as, link = deliveredLink, guid = cand.ibGuid }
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
            local swapKey = (cand.eid or 0) .. ":" .. (cand.sfx or 0)
            vp.swapAttempts[swapKey] = (vp.swapAttempts[swapKey] or 0) + 1
            AP:ScheduleValdrisStep((resBk == "picked") and 0.01 or 0.04)
            return true, "bank_take", cand
        end

        if cand.isEquipped then
            local swapWait = (vp.nextSwapAt or 0) - now
            if swapWait > 0 then
                AP:ScheduleValdrisStep(math_max(0.02, swapWait))
                return false, "equip_settle"
            end
            local okEq, resEq = AP:PickEquippedItemForValdris(cand.invSlot, {
                silent = true,
                keepPicker = true,
                onReady = function(fb, fs, origInv)
                    vp.activeEquippedRestore = { invSlot = origInv, entry = cand.eid, sfx = cand.sfx or 0, bag = fb, slot = fs, link = GetContainerItemLink(fb, fs) }
                    if vp.running then AP:ScheduleValdrisStep(0.01) end
                end,
            })
            if not okEq then
                if resEq == "slot_locked" and (vp.eqLockRetries or 0) < 5 then
                    vp.eqLockRetries = (vp.eqLockRetries or 0) + 1
                    AP:ScheduleValdrisStep(0.10)
                    return false, "equip_slot_locked"
                end
                vp.eqLockRetries = 0
                vp.skip[cand.key] = resEq or "unequip_err"
                AP:ScheduleValdrisStep(0.01)
                return false, resEq
            end
            vp.eqLockRetries = 0
            local swapKey = (cand.eid or 0) .. ":" .. (cand.sfx or 0)
            vp.swapAttempts[swapKey] = (vp.swapAttempts[swapKey] or 0) + 1
            AP:ScheduleValdrisStep((resEq == "picked") and 0.01 or 0.04)
            return true, "unequip", cand
        end

        local rec = vp.readyInfo[cand.key]
        if not rec then
            -- Metronome anti-flood pacing: always >= 0.42s after ANY addon whisper (server OnAddonMessage drops <250ms),
            -- and during a long DO cooldown (>0.70s left) spread QUERY toward midpoint (~0.85s after RESULT) to avoid 2-packet bursts.
            local qWait = GetValdrisWhisperWait(now)
            local remDo = (vp.nextDoAt or 0) - now
            if remDo > 0.70 and (vp.lastResultOkAt or 0) > 0 and (now - vp.lastResultOkAt) < 3.5 then
                local midTarget = math.min((vp.nextDoAt or 0) - 0.65, vp.lastResultOkAt + 0.85)
                if midTarget > now then
                    qWait = math_max(qWait, midTarget - now)
                end
            end
            if qWait > 0 then
                AP:ScheduleValdrisStep(math_max(0.02, qWait))
                RefreshValdrisRunningBtn()
                return false, "query_wait"
            end
            local sent = SendIProgSrv("ACMSG_IPROG_QUERY", cand.bag .. ":" .. cand.slot)
            if not sent then
                AP:StopValdrisAutoUpgrade("Ошибка отправки запроса")
                return false, "send_failed"
            end
            local sentAt = GetTime()
            vp.inFlightQuery = { key = cand.key, bag = cand.bag, slot = cand.slot, link = cand.link, entry = cand.eid, sfx = cand.sfx or 0, forge = cand.forge or 0, at = sentAt }
            AP:ScheduleValdrisStep(0.20)
            RefreshValdrisRunningBtn()
            return true, "query", cand
        end

        local curLk = (type(GetContainerItemLink) == "function") and GetContainerItemLink(cand.bag, cand.slot)
        if curLk ~= cand.link or not rec.guid or rec.guid <= 0
            or rec.entry ~= cand.eid or rec.suffix ~= cand.sfx or rec.next > AP:GetValdrisMaxTier() then
            vp.readyInfo[cand.key] = nil
            vp.staleSlotHits = vp.staleSlotHits or {}
            local hits = (vp.staleSlotHits[cand.key] or 0) + 1
            vp.staleSlotHits[cand.key] = hits
            if hits >= 3 then
                vp.skip[cand.key] = "stale_slot"
                MarkValdrisSkipItem(cand.eid, cand.sfx, cand.forge, "stale_slot")
            end
            AP:ScheduleValdrisStep(0.04)
            return false, "stale_slot"
        end

        if now < (vp.nextDoAt or 0) then
            AP:ScheduleValdrisStep(math_max(0.01, (vp.nextDoAt or now) - now))
            RefreshValdrisRunningBtn()
            return false, "throttle_wait"
        end

        -- Snapshot occupied bag slots so relocation to another bag/slot resolves in 0ms instead of timing out 2.5s
        local beforeLinks = SnapshotBagLinks()

        local sent = SendIProgSrv("ACMSG_IPROG_DO", rec.bag .. ":" .. rec.slot .. ":" .. rec.guid)
        if not sent then
            AP:StopValdrisAutoUpgrade("Ошибка отправки улучшения")
            return false, "send_failed"
        end
        local doAt = GetTime()
        vp.lastDoSentAt = doAt
        -- CheckThrottle runs before Perform, including a refused upgrade.
        vp.nextDoAt = doAt + AP:GetValdrisEffectiveDelay()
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
            at = doAt,
        }
        vp.lastName = cand.name
        AP:ScheduleValdrisStep(0.25)
        RefreshValdrisRunningBtn()
        return true, "do", cand
    end

    -- The current HELLO has no capability bit. A shown PrimeHelper panel
    -- alone proves nothing. Never use a paid operation as a support probe.
    local function BatchSupported()
        return not vp.batchUnavailable and (AP.isHardmode or vp.batchConfirmed)
    end

    local function BatchOptions()
        local cfg = _G.PrimeHelperCfg
        -- Custom_ItemProgress.allCfg() defaults to an empty table (bags on).
        if type(cfg) ~= "table" then return false, 2 end
        local quality = ({ 2, 3, 4 })[tonumber(cfg.qi) or 1] or 2
        return not not cfg.eqOnly, quality
    end

    local function BatchScope(equippedOnly, minimum)
        return (equippedOnly and "только надетые" or "надетые и сумки")
            .. ", от " .. ({ [2] = "зелёных", [3] = "синих", [4] = "фиолетовых" })[minimum]
    end

    -- Require an explicit suffix, including zero. A short link is not
    -- evidence that a bag contains a different variant of a worn item.
    local function BatchKey(link)
        local id, suffix = link:match("item:(%d+):[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d+)")
        if id then return id .. ":" .. tonumber(suffix) end
    end

    local function CheckBatch(equippedOnly, minimum)
        local before, hasWorn = SnapshotBagLinks(true), false
        if not before then return nil, "Дождитесь загрузки вещей в сумках." end
        local target = AP:GetValdrisMaxTier()
        local eligible, seen = 0, {}
        local function check(link, inv, bag, slot)
            if not link then return true end
            local key = BatchKey(link)
            if not key then return false, "Дождитесь загрузки меток вещей." end
            local name, q, _, loc = ResolveItemEquipMeta(link, AP.ExtractItemId(link))
            if not name or not q then return false, "Дождитесь загрузки вещей." end
            if q < minimum or (not inv and (not loc or loc == "")) then return true end
            if (inv and IsInventoryItemLocked and IsInventoryItemLocked(inv)) or (bag and IsBagSlotLocked(bag, slot)) then
                return false, "Одна из вещей занята."
            end
            local id, suffix = AP.ExtractItemId(link), AP.ExtractSuffix(link)
            local tier = inv and ResolveEquipForge(inv, id, link) or ResolveBagForge(bag, slot, id, link)
            if seen[key] then return false, "Для одинаковых вещей используйте обычную ковку." end
            seen[key] = true
            if inv then hasWorn = true end
            if tier >= 3 then return true end
            -- A completed Titan tier credits all lower tiers of this variant.
            -- Perform rejects it as FULLY_ABSORBED without charging any dust.
            if type(_G.CustomAttuneAbsorbedTier) == "function" then
                local ok, earned = pcall(_G.CustomAttuneAbsorbedTier, id, suffix)
                if ok and earned == 3 then return true end
            end
            if tier >= target or AP:IsItemBlacklisted(id, tier) then
                return false, "Сервер не учитывает цель или чёрный список. Используйте обычную ковку."
            end
            local ready, reason = EvalItemForValdris(id, suffix, tier, target, link, loc, bag, slot, inv)
            -- ALL cannot respect the player's exclusions. In particular it
            -- could pay for a lower tier already credited towards the goal.
            if reason == "max_tier" then return false, "Есть уже поглощённые ступени. Используйте обычную ковку." end
            if ready then
                if inv and not equippedOnly and tier < 2 then
                    local okTier, absorbed = pcall(_G.CustomAttuneAbsorbedTier, id, suffix)
                    local okStatus, nextDone = pcall(_G.CustomAttuneItemStatus, id, tier + 1, suffix)
                    if not okTier or not okStatus or nextDone or (absorbed and absorbed > tier) then
                        return false, "Есть риск двойной ковки. Выберите «Только надетые» у Валдриса."
                    end
                end
                eligible = eligible + 1
            elseif reason ~= "unabsorbed" and reason ~= "morkel" and reason ~= "no_attune" then
                return false, "Есть исключения. Используйте обычную ковку."
            end
            return true
        end
        for _, def in ipairs(EQUIP_SLOTS) do
            local link = GetInventoryItemLink("player", def.id)
            if not link and GetInventoryItemID and GetInventoryItemID("player", def.id) then
                return nil, "Дождитесь загрузки экипировки."
            end
            local ok, why = check(link, def.id)
            if not ok then return nil, why end
        end
        for pos, link in pairs(before) do
            if not equippedOnly then
                local ok, why = check(link, nil, math_floor(pos / 100), pos % 100)
                if not ok then return nil, why end
            else
                local key = BatchKey(link)
                if not key then return nil, "Дождитесь загрузки меток вещей." end
                if seen[key] then return nil, "В сумке есть копия надетой вещи. Используйте обычную ковку." end
            end
        end
        if eligible == 0 then return nil, "Нет готовых вещей для этих условий." end
        if hasWorn and not FindFreeNormalBagSlot() then return nil, "Освободите место в обычной сумке." end
        return eligible
    end

    -- Custom_Attune refreshes FORGE_MAP after bag and equipment changes.
    -- A missing E row means tier zero only for the item equipped at that
    -- snapshot. Do not copy inferred tiers from a later bag/slot cache.
    local confirmedLinks, confirmedTiers = {}, {}
    local function ObserveForgeMap(_, prefix)
        if prefix ~= "ASMSG_FORGE_MAP" or not GetInventoryItemLink then return end
        for _, def in ipairs(EQUIP_SLOTS) do
            confirmedLinks[def.id] = GetInventoryItemLink("player", def.id)
            confirmedTiers[def.id] = AP.forgeEquip[def.id] or 0
        end
        local batch = vp.batch or vp.nativeClick
        if not batch then return end
        batch.results = {}
        for bag, slots in pairs(AP.forgeBag) do
            if bag >= 0 and bag <= 4 then
                for slot, tier in pairs(slots) do
                    local link = GetContainerItemLink(bag, slot)
                    if link then batch.results[bag * 100 + slot] = { link = link, tier = tier } end
                end
            end
        end
    end
    AP:RegisterCallback("FORGE_UPDATED", ObserveForgeMap)

    -- Only the native panel sends ALL. Its reply contains counts, no slot
    -- or new GUID. Snapshot at the actual click, never at the ATP preview.
    local function NativeSnapshot()
        local before = SnapshotBagLinks(true)
        if not before or not GetInventoryItemLink or not GetContainerItemLink or not GetContainerNumSlots then return {} end
        local seen, worn, hands = {}, {}, {}
        for _, link in pairs(before) do
            local key = BatchKey(link)
            if not key then return {} end
            seen[key] = true
        end
        for _, def in ipairs(EQUIP_SLOTS) do
            local link = GetInventoryItemLink("player", def.id)
            if link then
                local key = BatchKey(link)
                if not key then return {} end
                local id, suffix = AP.ExtractItemId(link), AP.ExtractSuffix(link)
                local _, quality, _, loc = ResolveItemEquipMeta(link, id)
                local tier = confirmedTiers[def.id]
                local eligible = AP.forgeMapLoaded and confirmedLinks[def.id] == link and tier and tier >= 0 and tier < 3
                    and loc and loc ~= "" and EvalItemForValdris(id, suffix, tier, AP:GetValdrisMaxTier(), link, loc, nil, nil, def.id)
                local r = { invSlot = def.id, key = key, quality = quality, duplicate = seen[key] ~= nil, from = eligible and tier or nil }
                if def.id == 16 or def.id == 17 then hands[def.id] = key end
                if type(seen[key]) == "table" then seen[key].duplicate = true end
                seen[key] = r
                if eligible then worn[#worn + 1] = r end
            elseif GetInventoryItemID and GetInventoryItemID("player", def.id) then
                return {}
            end
        end
        return { before = before, worn = worn, hands = hands }
    end

    local function ObserveNativeClick(frame)
        local button = rawget(_G, "ItemProgressAllGo")
        if type(button) ~= "table" or button == vp.observedAll or not frame.LeftInset
            or type(button.GetParent) ~= "function" or button:GetParent() ~= frame.LeftInset
            or type(button.HookScript) ~= "function" then return end
        -- Observe only. The button may decline a click while busy. A snapshot
        -- is actionable only if the transport observer also saw the request.
        button:HookScript("PreClick", function()
            vp.nativeClick = NativeSnapshot()
        end)
        button:HookScript("PostClick", function() vp.nativeClick = nil end)
        vp.observedAll = button
    end

    local function CancelAutoOpen()
        if AP.Cancel then
            AP.Cancel("ap_valdris_autoopen")
            AP.Cancel("ap_valdris_open")
        end
    end

    function SS.onNativeForgeAll(now, body)
        -- A single stock click can pass through both observed transports.
        -- Its PreClick snapshot stays valid until PostClick, never longer.
        local click = vp.nativeClick
        if click and click == vp.batch and click.body == body then return end
        CancelAutoOpen()
        -- A second request before settling cannot be paired with either
        -- anonymous reply. Let the server finish, leave equipment to the user.
        local overlap = AP.HasValdrisPendingOps(vp) or vp.inFlightDo or AP.BankActionBusy()
        local batch = click or NativeSnapshot()
        batch.body = body
        local minimum = tonumber(tostring(body):match("^[01]:([234])$"))
        if overlap or not minimum or vp.batchUnavailable then batch.worn = nil end
        if overlap and (vp.pendingBankTake or vp.pendingBankReturn or vp.pendingUnequip
            or vp.activeBankReturn or vp.activeEquippedRestore) then
            -- The native pass may already have replaced a queued item's GUID.
            -- Keep the outstanding DO for its receipt, discard stale moves.
            vp.pendingBankTake, vp.pendingBankReturn, vp.pendingUnequip = nil, nil, nil
            vp.activeBankReturn, vp.activeEquippedRestore = nil, nil
            AP.Chat("|cffffd200[Прогрессия]|r Ковка начата во время перекладки. Проверьте сумки и снаряжение.")
        end
        if vp.running then AP:StopValdrisAutoUpgrade("Запущена штатная ковка.") end
        batch.started, batch.minimum = now, minimum
        vp.batch = batch
        vp.passiveInfo, vp.readyInfo = {}, {}
        vpDrv:Show()
        RefreshValdrisBar()
    end

    function AP:StartValdrisBatch()
        CancelAutoOpen()
        if not BatchSupported() then return false, "Массовая ковка здесь не подтверждена. Используйте ЛКМ." end
        if not IsValdrisFrameOpen() or IsValdrisDispTabOpen() or not vp.hello or not vp.hello.enabled then
            return false, "Откройте вкладку ковки у Валдриса."
        end
        if not AP.forgeMapLoaded then
            RequestOpenRead("ACMSG_FORGE_SYNC")
            return false, "Дождитесь загрузки ступеней ковки."
        end
        if vp.running or AP.HasValdrisPendingOps(vp) or IsPlayerBusyCombatOrDead()
            or (CursorHasItem and CursorHasItem()) or (SpellIsTargeting and SpellIsTargeting()) then
            return false, "Дождитесь окончания боя или текущего действия."
        end
        if AP.BankActionBusy() then return false, "Дождитесь окончания операции в хранилище." end
        if AP:GetSetting("valdrisIncludeEquipped") ~= true then return false, "Включите «Надетые»." end
        local now = GetTime()
        if now < (vp.nextDoAt or 0) or GetValdrisWhisperWait(now) > 0 then return false, "Дождитесь ответа Валдриса." end
        local equippedOnly, minimum = BatchOptions()
        local count, err = CheckBatch(equippedOnly, minimum)
        if not count then return false, err end
        AP.Chat("|cff38bdf8[Прогрессия]|r Проверка без расхода пыли. По оценке ATP подходит " .. count
            .. " шт. (" .. BatchScope(equippedOnly, minimum) .. "). Сверьте настройки и нажмите «Улучшить всё» у Валдриса."
            .. " Пыль тратится за каждую вещь. Банк, цель и исключения ATP не учитываются.")
        return true
    end

    -- The server can put a newly forged item outside the temporary slot.
    -- Only a unique, newly arrived variant can go back into the empty slot.
    -- No equip-by-name fallback, binding confirmations or repeated clicks.
    local function TryBatchRestore(batch, r)
        if r.duplicate or r.changed or not r.quality or not PickupContainerItem or not EquipCursorItem then return "skip" end
        if r.attempted then return "wait" end
        if IsPlayerBusyCombatOrDead() or AP.IsCombatLocked() or not CursorHasItem or CursorHasItem()
            or (UnitCastingInfo and UnitCastingInfo("player")) or (UnitChannelInfo and UnitChannelInfo("player"))
            or (UnitOnTaxi and UnitOnTaxi("player")) or (SpellIsTargeting and SpellIsTargeting())
            or (IsInventoryItemLocked and IsInventoryItemLocked(r.invSlot)) then return "wait" end
        for _, def in ipairs(EQUIP_SLOTS) do
            local link = GetInventoryItemLink("player", def.id)
            if link then
                local key = BatchKey(link)
                if not key then return "wait" end
                if key == r.key then return "skip" end
                -- Equipping a two-handed weapon could evict a new off-hand.
                if (r.invSlot == 16 or r.invSlot == 17) and def.id == 33 - r.invSlot
                    and key ~= batch.hands[def.id] then return "skip" end
            elseif GetInventoryItemID and GetInventoryItemID("player", def.id) then
                return "wait"
            end
        end
        local links = SnapshotBagLinks(true)
        local found
        if not links then return "wait" end
        for pos, link in pairs(links) do
            local key = BatchKey(link)
            if not key then return "wait" end
            if key == r.key then
                if found or batch.before[pos] then return "skip" end
                found = pos
            end
        end
        if not found then return "wait" end
        -- A success for a bag item is not proof that a manually removed
        -- piece was upgraded. Require a later server row for its exact slot.
        local result = batch.results and batch.results[found]
        if not result or result.link ~= links[found] or result.tier ~= r.from + 1 then return "wait" end
        local b, s = math_floor(found / 100), found % 100
        if IsBagSlotLocked(b, s) then return "wait" end
        r.attempted = true
        if not pcall(PickupContainerItem, b, s) or not CursorHasItem() then return "skip" end
        if not AP.IsCombatLocked() and not GetInventoryItemLink("player", r.invSlot)
            and not (GetInventoryItemID and GetInventoryItemID("player", r.invSlot)) then
            pcall(EquipCursorItem, r.invSlot)
        end
        if CursorHasItem() then ClearCursorSafe(); return "skip" end
        vp.pauseEquipUntil = GetTime() + 1
        return "equipping"
    end

    local function UpdateBatch(now)
        local batch = vp.batch
        if not batch then return end
        if not batch.settle then
            if now - batch.started < 8 then return end
            vp.batchUnavailable = true
            AP.Chat("|cffffd200[Прогрессия]|r Нет ответа на массовую ковку. Проверьте вещи. Повторного запроса не будет.")
        elseif now < (batch.retryAt or batch.settle) then
            return
        elseif batch.done > 0 then
            if not batch.checked and batch.worn then
                -- ALL cannot identify which items were upgraded. More empty
                -- source slots than successes means an unrelated move.
                local missing = 0
                for _, r in ipairs(batch.worn) do
                    if (not r.quality or r.quality >= batch.minimum) and not GetInventoryItemLink("player", r.invSlot) then
                        missing = missing + 1
                    end
                end
                if missing > batch.done then batch.worn = nil end
                batch.checked = true
            end
            if not batch.worn then batch.worn, batch.skipped = {}, true end
            for i = #batch.worn, 1, -1 do
                local r = batch.worn[i]
                local current = GetInventoryItemLink("player", r.invSlot)
                local status
                if current then
                    if r.attempted and BatchKey(current) ~= r.key then batch.skipped = true end
                elseif not r.quality or r.quality >= batch.minimum then
                    status = now < batch.settle + 3 and TryBatchRestore(batch, r) or "skip"
                    if status == "skip" then batch.skipped = true end
                end
                if status == "equipping" then break end
                if status ~= "wait" then table.remove(batch.worn, i) end
            end
            if #batch.worn > 0 then
                batch.retryAt = now + 0.12
                return
            end
            if batch.skipped then AP.Chat("|cffffd200[Прогрессия]|r Проверьте сумки и снаряжение. Безопасный возврат не подтверждён.") end
        end
        vp.batch = nil
        RefreshValdrisBar()
        if vpPicker and vpPicker:IsShown() then RefreshValdrisPicker() end
    end

    function AP:StartValdrisAutoUpgrade()
        if SS.ib.incomplete and AP:GetSetting("valdrisIncludeBank") ~= false then
            return false, "Откройте Банк вещей и дождитесь полного списка."
        end
        if AP.BankActionBusy() then return false, "Дождитесь окончания операции в хранилище." end
        if vp.batch or vp.running or AP.HasValdrisPendingOps(vp) then return false, "Дождитесь окончания ковки и возврата вещей." end
        if CursorHasItem and CursorHasItem() then return false, "Сначала положите вещь с курсора." end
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
            RequestOpenRead("ACMSG_IPROG_SYNC")
        end
        vp.running = true
        vp.bankRequested, vp.bankWaitUntil = nil, nil
        RefreshValdrisWhisperHold(GetTime())
        PurgeTransientValdrisKnownSkip()
        if not (type(SpellIsTargeting) == "function" and SpellIsTargeting()) then
            ClearCursorSafe()
        end
        CapValdrisNextDoAt()
        vp.throttleMargin = VALDRIS_DEFAULT_MARGIN
        vp.throttleSec = AP:GetValdrisEffectiveDelay()
        vp.skip = {}
        vp.skipItem = {}
        vp.skipItemAny = {}
        vp.sessionNoRule = {}
        vp.swapAttempts = {}
        vp.staleSlotHits = {}
        vp.unequipRetries = {}
        vp.bankTakeRetries = {}
        vp.queryTimeouts = {}
        vp.consecQueryTimeouts = 0
        vp.bagForgeSyncExpectedAt = 0
        vp.endUnlockRetries = 0
        vp.eqLockRetries = 0
        vp.throttleStreak = 0
        ResetTierCache()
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
        vp.nextSwapAt = 0
        vp.lastRestoreBag, vp.lastRestoreSlot, vp.lastRestoreAt = nil, nil, 0
        vp.warmRetries = 0
        vp.warmAttempts = {}
        vp.lastError = nil
        ClearPendingActions()
        if vp.activeEquippedRestore and ((vp.activeEquippedRestore.restoreTries or 0) >= 12 or (GetTime() - (vp.activeEquippedRestore.startedAt or GetTime())) > 4.0) then
            vp.activeEquippedRestore = nil
        end
        if vp.activeBankReturn and (vp.bankSpaceFull or (vp.activeBankReturn.returnTries or 0) >= 5 or (GetTime() - (vp.activeBankReturn.startedAt or GetTime())) > 4.0) then
            vp.activeBankReturn = nil
        end
        vp.bankSpaceFull = false
        if vpPicker and vpPicker:IsShown() then vpPicker:Hide() end
        -- Release any bag slot currently held locked by ItemProgressItemSlot BEFORE scanning candidates
        if type(GetContainerNumSlots) == "function" and not (type(CursorHasItem) == "function" and CursorHasItem()) then
            local anyBagLocked = false
            for b = 0, 4 do
                local nS = GetContainerNumSlots(b) or 0
                for s = 1, nS do
                    if IsBagSlotLocked(b, s) then
                        anyBagLocked = true
                        break
                    end
                end
                if anyBagLocked then break end
            end
            if anyBagLocked then ClearValdrisSlotIfLocked(true) end
        end
        RefreshValdrisBar()
        return AP:RunValdrisStep()
    end

    local function BumpValdrisThrottle(isThrottled)
        if isThrottled and AP:GetValdrisDelaySec() <= 0 then
            vp.cleanStreak = 0
            vp.throttleMargin = math.min(VALDRIS_MAX_MARGIN, math_max(VALDRIS_DEFAULT_MARGIN, vp.throttleMargin or VALDRIS_DEFAULT_MARGIN) + 0.10)
            vp.throttleSec = AP:GetValdrisEffectiveDelay()
        end
        local baseWait = isThrottled and 0.50 or 0.35
        return math.min(2.0, baseWait * (vp.throttleStreak or 1))
    end

    local IPROG_HANDLERS = {
        ASMSG_IPROG_ALL = function(msg, now)
            local done, _, reason = msg:match("^(%d+):(%d+):(.*)$")
            if not done then done = msg:match("^(%d+):%d+$") end
            if not done then return end
            -- A synchronous reply may precede the secure transport post-hook.
            local batch = vp.nativeClick or vp.batch
            if not batch or batch.settle then return end
            vp.batchConfirmed, vp.batchUnavailable = true, nil
            vp.passiveInfo, vp.readyInfo, vp.recentUpgradedSlot = {}, {}, {}
            batch.settle, batch.done = now + 0.35, tonumber(done)
            vp.doneCount = batch.done
            if reason == "far" then batch.worn = nil end
        end,
        ASMSG_IPROG_OPEN = function(msg)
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
                if AP:GetSetting("valdrisAutoOpen") == true and IsValdrisFrameOpen() and not vp.running and not vp.batch and not vp.batchUnavailable then
                    AP.After(0.42, function()
                        if IsValdrisFrameOpen() and not vp.running and not vp.batch and not vp.batchUnavailable and AP:GetSetting("valdrisAutoOpen") == true then
                            AP:StartValdrisAutoUpgrade()
                        end
                    end, "ap_valdris_autoopen")
                end
            end, "ap_valdris_open")
        end,

        ASMSG_IPROG_HELLO = function(msg)
            local proto, maxT, thrMs, rules, en = strsplit(":", msg)
            local thr = tonumber(thrMs) or 3000
            vp.hello = {
                proto = tonumber(proto) or 0,
                maxTier = tonumber(maxT) or 3,
                throttleMs = thr,
                rules = tonumber(rules) or 0,
                enabled = (tonumber(en) or 0) ~= 0,
            }
            vp.throttleMargin = math_max(VALDRIS_DEFAULT_MARGIN, vp.throttleMargin or VALDRIS_DEFAULT_MARGIN)
            vp.throttleSec = AP:GetValdrisEffectiveDelay()
            RefreshValdrisBar()
        end,

        ASMSG_IPROG_INFO = function(msg, now)
            local head, costRaw = strsplit("\t", msg)
            if not head then return end
            local bag, slot, guid, entry, sfx, cur, nxt, ruleId, st = strsplit(":", head)
            bag, slot, st = tonumber(bag), tonumber(slot), tonumber(st)
            if not bag or not slot or not st then return end
            vp.consecQueryTimeouts = 0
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
                if type(costRaw) == "string" and costRaw ~= "" then
                    local parsedCost = ParseIProgCostInfo(costRaw)
                    if parsedCost and #parsedCost > 0 then
                        vp.ruleCostByRule = vp.ruleCostByRule or {}
                        vp.ruleCostByRule[ruleN] = parsedCost
                    end
                end
            end
            local refLblInfo = nil
            if (st == IPROG_ST.UNSUPPORTED or st == IPROG_ST.NOT_ELIGIBLE) and entryNum > 0 then
                SaveValdrisKnownSkip(entryNum, st)
            elseif st == IPROG_ST.NO_RULE and entryNum > 0 then
                vp.sessionNoRule = vp.sessionNoRule or {}
                vp.sessionNoRule[entryNum .. ":" .. curN] = st
            elseif st == IPROG_ST.ABSORBED_MAX and entryNum > 0 then
                vp.absorbedMaxSession = vp.absorbedMaxSession or {}
                vp.absorbedMaxSession[entryNum .. ":" .. sfxN] = true
            elseif st == IPROG_ST.REFUND_LOCKED then
                local _, rl = MarkValdrisRefundBlocked(rBag, rSlot, nil, linkHere, entryNum)
                refLblInfo = rl
                if vp.activeEquippedRestore and vp.activeEquippedRestore.entry == entryNum then
                    MarkValdrisRefundBlocked(nil, nil, vp.activeEquippedRestore.invSlot, linkHere, entryNum)
                end
                if vp.passiveInfo and rBag and rSlot then
                    vp.passiveInfo[rBag .. ":" .. rSlot] = nil
                end
            end
            local q = vp.inFlightQuery
            local forQuery = vp.running and q and q.bag == rBag and q.slot == rSlot
            local active = vp.activeBankReturn or vp.activeEquippedRestore
            local sameSlot = active and active.bag == rBag and active.slot == rSlot
            if st == IPROG_ST.OK and (not Matches(linkHere, entryNum, sfxN)
                or (forQuery and (q.link ~= linkHere or q.sfx ~= sfxN or q.entry ~= entryNum))
                or (sameSlot and active.guid and active.guid > 0 and active.guid ~= guidN)) then
                if vp.passiveInfo and rBag and rSlot then vp.passiveInfo[rBag .. ":" .. rSlot] = nil end
                if forQuery then
                    vp.inFlightQuery = nil
                    if sameSlot and active == vp.activeBankReturn then vp.activeBankReturn = nil end
                    AP:StopValdrisAutoUpgrade("Вещь в сумке сменилась. Проверьте снаряжение и банк.")
                end
                return
            end
            if Matches(linkHere, entryNum, sfxN) and IPROG_TIER_KNOWN[st] then
                RememberBagTier(rBag, rSlot, linkHere, curN)
                if st == IPROG_ST.OK and guidN > 0 then
                    vp.passiveInfo = vp.passiveInfo or {}
                    vp.passiveInfo[rBag .. ":" .. rSlot] = {
                        bag = rBag, slot = rSlot, guid = guidN, entry = entryNum,
                        suffix = sfxN, rule = ruleN, cur = curN, nxt = nxtN, link = linkHere, at = now,
                    }
                end
            end
            if not forQuery then
                if not vp.running then RefreshValdrisBar() end
                return
            end
            vp.inFlightQuery = nil
            local maxT = AP:GetValdrisMaxTier()
            local effEid = (entryNum > 0) and entryNum or (q.entry or 0)
            local effSfx = (entryNum > 0) and sfxN or (q.sfx or 0)
            local actualKey = rBag .. ":" .. rSlot .. ":" .. tostring(linkHere or q.link or "") .. ":" .. curN
            local function skipQuery(reason, anyTier)
                vp.skip[q.key] = reason
                vp.skip[actualKey] = reason
                MarkValdrisSkipItem(effEid, effSfx, curN, reason)
                if q.forge ~= nil and q.forge ~= curN then
                    MarkValdrisSkipItem(effEid, effSfx, q.forge, reason)
                end
                if anyTier then MarkValdrisSkipAnyTier(effEid, effSfx, reason) end
            end
            if st == IPROG_ST.OK then
                vp.throttleStreak = 0
                if curN < maxT and nxtN <= maxT and guidN > 0 then
                    if actualKey ~= q.key then vp.readyInfo[q.key] = nil end
                    vp.readyInfo[actualKey] = {
                        bag = rBag, slot = rSlot, guid = guidN, entry = effEid,
                        suffix = effSfx, rule = ruleN, cur = curN, next = nxtN,
                    }
                    if now >= (vp.nextDoAt or 0) then
                        AP:RunValdrisStep()
                    else
                        AP:ScheduleValdrisStep(math_max(0.01, (vp.nextDoAt or now) - now))
                    end
                else
                    if vp.activeEquippedRestore and effEid > 0 and vp.activeEquippedRestore.entry == effEid then
                        vp.activeEquippedRestore.knownForge = curN
                    end
                    skipQuery(guidN <= 0 and "bad_guid" or "max_tier", curN >= maxT)
                    AP:ScheduleValdrisStep(0.01)
                end
            elseif st == IPROG_ST.THROTTLED or st == IPROG_ST.BUSY then
                vp.throttleStreak = (vp.throttleStreak or 0) + 1
                if vp.throttleStreak >= 6 then
                    vp.throttleStreak = 0
                    skipQuery(st, false)
                    AP.Chat("|cffff8040[Прогрессия]|r Пропуск " .. tostring(linkHere or effEid) .. ": сервер слишком долго отвечает «занято».")
                    AP:ScheduleValdrisStep(0.05)
                else
                    -- QUERY throttled/busy must NOT permanently inflate DO's throttleMargin
                    local waitSec = math.min(1.5, 0.45 * vp.throttleStreak)
                    RefreshValdrisRunningBtn()
                    AP:ScheduleValdrisStep(waitSec)
                end
            elseif st == IPROG_ST.NO_RESOURCES then
                local needTier = (nxtN > 0) and nxtN or (curN + 1)
                local costList, _, anyZero = ParseIProgCostInfo(costRaw)
                -- NEVER set vp.blockedByTier[needTier] = true! On WoW Prime different ilvl/expansion brackets
                -- use completely different dusts/essences/shards/crystals for the SAME tier (e.g. Classic Astral Dust vs WotLK Infinite Dust).
                if ruleN > 0 then
                    vp.blockedRules = vp.blockedRules or {}
                    vp.blockedRules[ruleN] = true
                end
                if costList then
                    for ci = 1, #costList do
                        local cItem = costList[ci]
                        if cItem and cItem.entry and (cItem.have or 0) <= 0 then
                            vp.zeroReagents = vp.zeroReagents or {}
                            vp.zeroReagents[cItem.entry] = true
                        end
                    end
                end
                vp.noResSkippedCount = (vp.noResSkippedCount or 0) + 1
                if anyZero and effEid > 0 then
                    local _, qNow, ilvlNow = ResolveItemEquipMeta(linkHere or q.link, effEid)
                    local qSort, ilSort = ResolveValdrisSortMeta(effEid, effSfx, linkHere or q.link, qNow, ilvlNow)
                    vp.noResDeprio = vp.noResDeprio or {}
                    vp.noResDeprio[needTier .. ":" .. (qSort or 0) .. ":" .. math_floor((ilSort or 0) / 15)] = true
                end
                local missTxt, missEntry = FormatMissingCost(costList)
                local annKey = missEntry and ("m:" .. missEntry) or (ruleN > 0 and ("r:" .. ruleN) or ("t:" .. needTier))
                vp.noResAnnounced = vp.noResAnnounced or {}
                if not vp.noResAnnounced[annKey] then
                    vp.noResAnnounced[annKey] = true
                    if missTxt then
                        AP.Chat(string.format("|cffffd200[Прогрессия]|r Не хватает: %s для %s - пропускаю такие вещи, ищу другие.", missTxt, tostring(linkHere or effEid)))
                    else
                        AP.Chat(string.format("|cffffd200[Прогрессия]|r Не хватает ресурсов на %s (ступень %d) - ищу другие вещи.", tostring(linkHere or effEid), needTier))
                    end
                end
                skipQuery(IPROG_ST.NO_RESOURCES, false)
                AP:ScheduleValdrisStep(0.01)
            elseif st == IPROG_ST.ABSORBED_MAX then
                skipQuery(IPROG_ST.ABSORBED_MAX, true)
                AP:ScheduleValdrisStep(0.01)
            elseif st == IPROG_ST.REFUND_LOCKED then
                skipQuery(IPROG_ST.REFUND_LOCKED, true)
                AP.Chat("|cffffb020[Прогрессия]|r Пропуск " .. tostring(linkHere or effEid) .. ": идет срок возврата торговцу" .. (refLblInfo and (" (" .. refLblInfo .. ")") or "") .. ".")
                AP:ScheduleValdrisStep(0.01)
            else
                skipQuery(st, false)
                AP:ScheduleValdrisStep(0.01)
            end
        end,

        ASMSG_IPROG_RESULT = function(msg, now)
            local head, text = strsplit("\t", msg)
            local st, bag, slot, entry, from, to, newGuid = strsplit(":", head or "")
            st = tonumber(st)
            vp.consecQueryTimeouts = 0
            bag, slot = tonumber(bag), tonumber(slot)
            entry = tonumber(entry) or 0
            from, to = tonumber(from) or 0, tonumber(to) or 0
            local newGuidN = tonumber(newGuid) or 0
            local d = vp.inFlightDo or vp.deferredDo
            if not d then
                if st == IPROG_ST.OK then
                    local effSec = AP:GetValdrisEffectiveDelay()
                    vp.lastResultOkAt = now
                    vp.nextDoAt = math_max(vp.nextDoAt or 0, now + effSec)
                    local rBag, rSlot = NormalizeIProgBagSlot(bag, slot)
                    if vp.passiveInfo and rBag and rSlot then
                        vp.passiveInfo[rBag .. ":" .. rSlot] = nil
                    end
                    local newLk = (rBag and rSlot and type(GetContainerItemLink) == "function") and GetContainerItemLink(rBag, rSlot) or nil
                    if rBag and rSlot and newLk and (entry == 0 or not AP.ExtractItemId or AP.ExtractItemId(newLk) == entry) then
                        AP.forgeBag = AP.forgeBag or {}
                        AP.forgeBag[rBag] = AP.forgeBag[rBag] or {}
                        AP.forgeBag[rBag][rSlot] = to
                        AP.forgeBagEid = AP.forgeBagEid or {}
                        AP.forgeBagEid[rBag] = AP.forgeBagEid[rBag] or {}
                        if entry > 0 then AP.forgeBagEid[rBag][rSlot] = entry end
                    end
                    if entry > 0 then
                        if AP.InvalidateItemStatus then AP:InvalidateItemStatus(entry) end
                        if AP.InvalidateZoneCache then AP:InvalidateZoneCache(nil) end
                    end
                    if type(SS._ibClearCaches) == "function" then SS._ibClearCaches(true) end
                    RefreshValdrisBar()
                    if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
                end
                return
            end
            if entry > 0 and d.entry and entry ~= d.entry then return end
            if slot and slot > 0 and d.slot and (d.slot ~= slot or d.bag ~= bag) then
                local b, s = NormalizeIProgBagSlot(bag, slot)
                local link = b and s and GetContainerItemLink(b, s)
                if st ~= IPROG_ST.OK or not Matches(link, d.entry, d.sfx)
                    or (d.beforeLinks and d.beforeLinks[b * 100 + s] == link) then return end
            end
            vp.inFlightDo = nil
            vp.deferredDo = nil
            local effEid = (entry > 0) and entry or (d and d.entry) or 0
            if st == IPROG_ST.OK then
                vp.doneCount = (vp.doneCount or 0) + 1
                vp.cleanStreak = (vp.cleanStreak or 0) + 1
                vp.throttleStreak = 0
                vp.staleSlotHits = {}
                vp.queryTimeouts = {}
                vp.endUnlockRetries = 0
                if vp.swapAttempts and effEid > 0 then
                    vp.swapAttempts[effEid .. ":" .. (d.sfx or 0)] = 0
                end
                if vp.cleanStreak >= 5 and (vp.throttleMargin or VALDRIS_DEFAULT_MARGIN) > VALDRIS_DEFAULT_MARGIN then
                    vp.cleanStreak = 0
                    vp.throttleMargin = math_max(VALDRIS_DEFAULT_MARGIN, (vp.throttleMargin or VALDRIS_DEFAULT_MARGIN) - 0.05)
                    vp.throttleSec = AP:GetValdrisEffectiveDelay()
                end
                local effSec = AP:GetValdrisEffectiveDelay()
                vp.throttleSec = effSec
                vp.lastResultOkAt = now
                vp.nextDoAt = now + effSec
                vp.readyInfo = {}
                local rBag, rSlot = NormalizeIProgBagSlot(bag, slot)
                rBag = rBag or d.bag
                rSlot = rSlot or d.slot
                if vp.passiveInfo then
                    if d.bag and d.slot then vp.passiveInfo[d.bag .. ":" .. d.slot] = nil end
                    if rBag and rSlot then vp.passiveInfo[rBag .. ":" .. rSlot] = nil end
                end
                AP.forgeBag = AP.forgeBag or {}
                local oldLk = (d.bag and d.slot and type(GetContainerItemLink) == "function") and GetContainerItemLink(d.bag, d.slot) or nil
                if d.bag and d.slot and (not oldLk or (entry > 0 and AP.ExtractItemId and AP.ExtractItemId(oldLk) ~= entry)) then
                    if AP.forgeBag[d.bag] then AP.forgeBag[d.bag][d.slot] = nil end
                    if AP.forgeBagEid and AP.forgeBagEid[d.bag] then AP.forgeBagEid[d.bag][d.slot] = nil end
                end
                if effEid > 0 then
                    vp.pendingRelocate = {
                        entry = effEid, sfx = d.sfx, newGuid = newGuidN,
                        fromBag = d.bag, fromSlot = d.slot, to = to, beforeLinks = d.beforeLinks, at = now,
                        echoedSource = rSlot and rSlot > 0 and not vp.activeEquippedRestore and not vp.activeBankReturn,
                    }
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
                AP.Chat(string.format("|cff40ff40[Прогрессия]|r +%d: %s (%d -> %d)", vp.doneCount, tostring(d.link or d.name or entry), from, to))
                RefreshValdrisRunningBtn()
                if vp.running then
                    AP:ScheduleValdrisStep(vp.pendingRelocate and 0.03 or 0.01)
                end
            elseif st == IPROG_ST.THROTTLED then
                vp.throttleStreak = (vp.throttleStreak or 0) + 1
                if vp.throttleStreak >= 6 then
                    vp.throttleStreak = 0
                    vp.skip[d.key] = IPROG_ST.THROTTLED
                    MarkValdrisSkipItem(effEid, d.sfx, d.from or from, IPROG_ST.THROTTLED)
                    AP.Chat("|cffff8040[Прогрессия]|r Пропуск " .. tostring(d.name or effEid) .. ": превышено число повторов при троттлинге.")
                    if vp.running then AP:ScheduleValdrisStep(0.05) end
                else
                    local waitSec = math_max(BumpValdrisThrottle(true), (AP:GetValdrisEffectiveDelay()))
                    vp.nextDoAt = now + waitSec
                    RefreshValdrisRunningBtn()
                    if vp.running then AP:ScheduleValdrisStep(waitSec) end
                end
            elseif st == IPROG_ST.NO_RESOURCES then
                local needTier = (to > 0) and to or ((from or 0) + 1)
                if (d.rule or 0) > 0 then
                    vp.blockedRules = vp.blockedRules or {}
                    vp.blockedRules[d.rule] = true
                end
                vp.noResSkippedCount = (vp.noResSkippedCount or 0) + 1
                vp.skip[d.key] = IPROG_ST.NO_RESOURCES
                MarkValdrisSkipItem(effEid, d.sfx, d.from or from, IPROG_ST.NO_RESOURCES)
                vp.lastError = (text and text ~= "") and text or "Не хватает ресурсов"
                local annKey = ((d.rule or 0) > 0) and ("r:" .. d.rule) or ("d:" .. effEid .. ":" .. needTier)
                vp.noResAnnounced = vp.noResAnnounced or {}
                if not vp.noResAnnounced[annKey] then
                    vp.noResAnnounced[annKey] = true
                    AP.Chat("|cffffd200[Прогрессия]|r " .. vp.lastError .. " на " .. tostring(d.link or d.name or effEid) .. " - ищу другие вещи.")
                end
                if vp.running then AP:ScheduleValdrisStep(0.01) end
            elseif st == IPROG_ST.ABSORBED_MAX then
                if effEid > 0 then
                    vp.absorbedMaxSession = vp.absorbedMaxSession or {}
                    vp.absorbedMaxSession[effEid .. ":" .. (d.sfx or 0)] = true
                    MarkValdrisSkipItem(effEid, d.sfx, d.from or from, IPROG_ST.ABSORBED_MAX)
                    MarkValdrisSkipAnyTier(effEid, d.sfx, IPROG_ST.ABSORBED_MAX)
                end
                vp.skip[d.key] = IPROG_ST.ABSORBED_MAX
                if vp.running then AP:ScheduleValdrisStep(0.01) end
            elseif st == IPROG_ST.REFUND_LOCKED then
                local rBag, rSlot = NormalizeIProgBagSlot(bag, slot)
                local lkNow = (rBag and rSlot and type(GetContainerItemLink) == "function") and GetContainerItemLink(rBag, rSlot) or (d and d.link)
                local _, refLbl = MarkValdrisRefundBlocked(rBag or (d and d.bag), rSlot or (d and d.slot), nil, lkNow, effEid)
                if vp.activeEquippedRestore and effEid > 0 and vp.activeEquippedRestore.entry == effEid then
                    MarkValdrisRefundBlocked(nil, nil, vp.activeEquippedRestore.invSlot, lkNow, effEid)
                end
                MarkValdrisSkipItem(effEid, d.sfx, d.from or from, IPROG_ST.REFUND_LOCKED)
                MarkValdrisSkipAnyTier(effEid, d.sfx, IPROG_ST.REFUND_LOCKED)
                vp.skip[d.key] = IPROG_ST.REFUND_LOCKED
                vp.lastError = "Срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "")
                AP.Chat("|cffffb020[Прогрессия]|r Пропуск " .. tostring(d.name or entry) .. ": идет срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "") .. ".")
                if vp.running then AP:ScheduleValdrisStep(0.01) end
            else
                vp.skip[d.key] = st or "err"
                MarkValdrisSkipItem(effEid, d.sfx, d.from or from, st or "err")
                vp.lastError = (text and text ~= "") and text or ("Код " .. tostring(st))
                AP.Chat("|cffff8040[Прогрессия]|r Пропуск " .. tostring(d.name or entry) .. ": " .. vp.lastError)
                if vp.running then AP:ScheduleValdrisStep(0.01) end
            end
        end,
    }

    function SS.onIProgMsg(prefix, msg)
        SS.tryHookValdris()
        local fn = IPROG_HANDLERS[prefix]
        if fn then fn(tostring(msg or ""), GetTime()) end
    end

    function SS.onValdrisBagUpdate()
        local hasPendingOps = AP.HasValdrisPendingOps(vp)
        local isOpen = IsValdrisFrameOpen()
        if not isOpen and not hasPendingOps then return end
        local anyResolved = false
        if vp.pendingRelocate then vp.pendingRelocate.retryAt = nil end
        if ResolvePendingRelocate() then anyResolved = true end
        if CheckPendingUnequip() then anyResolved = true end
        if CheckPendingBankTake() then anyResolved = true end
        if CheckPendingBankReturn() then anyResolved = true end
        if not vp.running and not vp.pendingRelocate and not vp.deferredDo then
            if vp.activeEquippedRestore then RestoreActiveEquippedItem() end
            if vp.activeBankReturn and GetValdrisWhisperWait(GetTime()) <= 0 then ReturnActiveBankItem() end
        end
        if not isOpen then return end
        if vp.running then
            RefreshValdrisRunningBtn()
            if anyResolved or (not vp.inFlightDo and not vp.inFlightQuery and GetTime() >= (vp.nextDoAt or 0)) then
                AP:ScheduleValdrisStep(0.01)
            end
        else
            if RequestValdrisUiRefresh then
                RequestValdrisUiRefresh()
            else
                RefreshValdrisBar()
                if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
            end
        end
    end

    function SS.onValdrisBindConfirm(slot)
        if vp._restoringEquip then
            vp._pendingBindSlot = tonumber(slot)
            return
        end
        local r = vp.activeEquippedRestore
        if r and r.confirmWaiting and not (AP.IsCombatLocked and AP.IsCombatLocked()) and (GetTime() - (vp.lastRestoreTryAt or 0)) < 0.8 then
            vp._pendingBindSlot = tonumber(slot)
            ConfirmValdrisEquipBind(r.invSlot)
        end
    end

    function SS.onValdrisUiError(msg, isProfErr)
        local r = vp.activeEquippedRestore
        if not r then return end
        if vp._restoringEquip or (GetTime() - (vp.lastRestoreTryAt or 0)) < 0.6 then
            if type(msg) == "string" and msg ~= "" then
                r.lastUiErr = msg
                if isProfErr then
                    r.fatalUiErr = true
                end
            end
        end
    end

    function SS.onValdrisEquipChanged(slotId)
        local batch = vp.batch or vp.nativeClick
        if batch and batch.worn and slotId and GetInventoryItemLink("player", slotId) then
            for _, item in ipairs(batch.worn) do
                if item.invSlot == slotId then item.changed = true end
            end
        end
        local r = vp.activeEquippedRestore
        if not r or not slotId or slotId ~= r.invSlot then return end
        if FinishEquip(r, GetTime()) and vp.running then AP:ScheduleValdrisStep(0.08) end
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

        local hdr = PS.MakeText(m, "H", 12, "GameFontNormalSmall")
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

        local title = PS.MakeText(pf, "H", 13.5, "GameFontNormal")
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
        local srchPh = PS.MakeText(srchBg, "R", 11.5, "GameFontDisableSmall")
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

        local emptyFs = PS.MakeText(pf, "R", 12, "GameFontDisableSmall")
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

            local nm = PS.MakeText(r, "B", 11.5)
            nm:SetPoint("TOPLEFT", icBox, "TOPRIGHT", 6, -1)
            nm:SetSize(294, 14)
            nm:SetJustifyH("LEFT")
            if nm.SetWordWrap then nm:SetWordWrap(false) end
            r.nameFs = nm

            local sub = PS.MakeText(r, "R", 10.5, "GameFontNormalSmall")
            sub:SetPoint("BOTTOMLEFT", icBox, "BOTTOMRIGHT", 6, 1)
            sub:SetSize(294, 12)
            sub:SetJustifyH("LEFT")
            if sub.SetWordWrap then sub:SetWordWrap(false) end
            r.subFs = sub

            local st = PS.MakeText(r, "B", 11)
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
                        AP.Chat("|cffffd200[Прогрессия]|r " .. msg)
                    end
                    return
                end
                if d.isEquipped then
                    local ok, reason = AP:PickEquippedItemForValdris(d.invSlot)
                    if not ok and DEFAULT_CHAT_FRAME then
                        AP.Chat("|cffffd200[Прогрессия]|r " .. tostring(reason))
                    end
                elseif d.isBank then
                    local ok, reason = AP:PickBankItemForValdris(d.ibGuid, d.link, d.forge)
                    if not ok and DEFAULT_CHAT_FRAME then
                        AP.Chat("|cffffd200[Прогрессия]|r " .. tostring(reason))
                    end
                else
                    local ok, reason = AP:PickBagItemForValdris(d.bag, d.slot)
                    if not ok and reason and DEFAULT_CHAT_FRAME then
                        AP.Chat("|cffffd200[Прогрессия]|r " .. tostring(reason))
                    end
                end
            end)
            rows[i] = r
        end
        pf.rows = rows

        local footFs = PS.MakeText(pf, "R", 11, "GameFontDisableSmall")
        footFs:SetPoint("BOTTOMLEFT", 10, 8)
        footFs:SetText("Колесо / ползунок: прокрутка | Alt+ЛКМ: сумка или слот")
        pf.footFs = footFs

        local pageFs = PS.MakeText(pf, "B", 11)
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
        f:SetSize(706, 26)
        f:SetPoint("TOPLEFT", ipf, "TOPLEFT", 14, -45)
        f:SetFrameStrata("HIGH")
        f:SetFrameLevel((ipf.GetFrameLevel and ipf:GetFrameLevel() or 1) + 12)
        PS.StyleBox(f, 0.90, true)
        f:SetBackdropBorderColor(0.78, 0.64, 0.32, 0.24)

        local pickBtn = PS.MakeBtn(f, 132, 20, "", "dark")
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

        local goBtn = PS.MakeBtn(f, 102, 20, "Улучшать (0)", "dark")
        goBtn:SetPoint("LEFT", pickBtn, "RIGHT", 3, 0)
        goBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        goBtn:SetScript("OnClick", function(_, mBtn)
            if vpSortMenu then vpSortMenu:Hide() end
            if vp.running then
                AP:StopValdrisAutoUpgrade("user")
            elseif HasPendingMove() then
                AP.Chat("|cffffd200[Прогрессия]|r Дождитесь окончания текущей операции.")
            elseif mBtn == "LeftButton" and IsShiftKeyDown and IsShiftKeyDown() then
                local ok, reason = AP:StartValdrisBatch()
                if not ok then AP.Chat("|cffffd200[Прогрессия]|r " .. reason) end
            elseif mBtn == "RightButton" then
                vp.skip = {}
                vp.skipItem = {}
                vp.skipItemAny = {}
                vp.sessionNoRule = {}
                ResetTierCache()
                ClearAllActions()
                vp.bankSpaceFull = false
                vp.endUnlockRetries = 0
                vp.throttleMargin = VALDRIS_DEFAULT_MARGIN
                vp.throttleSec = AP:GetValdrisEffectiveDelay()
                PurgeTransientValdrisKnownSkip()
                CapValdrisNextDoAt()
                local sum = RefreshValdrisBar() or AP:GetValdrisUpgradeSummary(false)
                AP.Chat(string.format("|cff38bdf8[Прогрессия]|r В очереди: %d (сумки: %d, банк: %d, надето: %d | цель<=%d, сорт=%s).",
                    sum.totalEligible or 0, sum.bagCount or 0, sum.bankCount or 0, sum.equipCount or 0,
                    sum.maxTier or 3, tostring(sum.sortMode or "default")))
                local hint = WornHint(sum.excludedEquipped)
                if hint then AP.Chat("|cffffd200[Прогрессия]|r " .. hint) end
            else
                local ok, reason = AP:StartValdrisAutoUpgrade()
                if not ok and reason ~= "done" and reason ~= "closed" and reason ~= "warming" and reason ~= "stopped" and DEFAULT_CHAT_FRAME then
                    AP.Chat("|cffffd200[Прогрессия]|r " .. tostring(reason or "нет подходящих вещей"))
                end
            end
        end)
        goBtn:SetScript("OnEnter", function(self)
            local sum = AP:GetValdrisUpgradeSummary(false)
            local sDef = GetValdrisSortDef(sum.sortMode)
            local effSec, isCust, srvBase = AP:GetValdrisEffectiveDelay()
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Автоулучшение вещей (AttuneParser)|r")
            GameTooltip:AddLine("ЛКМ запускает или останавливает ковку до выбранной ступени. Учитываются галочки «Банк» и «Надетые».", 0.9, 0.9, 0.9, true)
            if BatchSupported() then
                local eqOnly, quality = BatchOptions()
                GameTooltip:AddLine("Shift + ЛКМ проверяет вещи и исключения без расхода пыли. Запуск за пыль - «Улучшить всё» у Валдриса.", 1, 0.82, 0.25, true)
                if not eqOnly then
                    GameTooltip:AddLine("Сначала эпические вещи и выше, затем остальные. В каждой группе сначала надетые.", 0.85, 0.9, 1, true)
                end
                GameTooltip:AddLine("Выбрано у Валдриса: " .. BatchScope(eqOnly, quality) .. ". Банк, цель и исключения ATP не учитываются.", 0.85, 0.9, 1, true)
            end
            if sum.bankIncomplete then
                GameTooltip:AddLine("Банк загружен не полностью. Откройте Банк вещей и дождитесь проверки меток.", 1, 0.82, 0.25, true)
            end
            ShowWornPreview(sum.excludedEquipped)
            GameTooltip:AddLine("ПКМ обновляет список.", 0.4, 1.0, 0.4, true)
            GameTooltip:AddLine("Порядок ковки: " .. sDef.menuLabel, 0.95, 0.85, 0.4, true)
            GameTooltip:AddLine(string.format("Интервал ковки: %s (Настройки или /ap vdelay)",
                isCust and string.format("%.1fс (свой)", effSec) or string.format("Авто %.2fс (сервер %.1fс)", effSec, srvBase)), 0.78, 0.90, 1.0, true)
            GameTooltip:AddLine(string.format("В очереди: %d (сумки: %d, банк: %d, надето: %d) | Улучшено: %d",
                sum.totalEligible or 0, sum.bagCount or 0, sum.bankCount or 0, sum.equipCount or 0, sum.doneCount or 0), 0.7, 0.85, 1.0, true)
            if sum.nextCand then
                local srcLbl = sum.nextCand.isBank and "Банк вещей" or (sum.nextCand.isEquipped and "Надето" or "Сумки")
                GameTooltip:AddLine(string.format("Следующая: %s (Т%d -> Т%d, %s)",
                    tostring(sum.nextCand.name or sum.nextCand.eid), sum.nextCand.forge or 0, (sum.nextCand.forge or 0) + 1, srcLbl), 0.55, 0.95, 0.65, true)
            end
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

        local sortBtn = CreateValdrisSortButton(f, 128, 20, "ANCHOR_TOP")
        sortBtn:SetPoint("LEFT", tierBtn, "RIGHT", 3, 0)
        f.sortBtn = sortBtn

        local incBkChk = CreateFrame("Button", nil, f)
        incBkChk:SetPoint("LEFT", sortBtn, "RIGHT", 5, 0)
        incBkChk:SetSize(54, 20)
        local bBox = CreateFrame("Frame", nil, incBkChk)
        bBox:SetPoint("LEFT", incBkChk, "LEFT", 0, 0)
        bBox:SetSize(15, 15)
        PS.StyleBox(bBox, 0.55, false)
        local bmk = PS.MakeText(bBox, "B", 10.5, "GameFontNormalSmall")
        bmk:SetPoint("CENTER", 0, 0)
        local blbl = PS.MakeText(incBkChk, "R", 11)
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
            GameTooltip:AddLine("Если метки ещё не загружены, откроется Банк вещей. Подходящие вещи вернутся в банк после ковки.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        incBkChk:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.incBkChk = incBkChk

        local incEqChk = CreateFrame("Button", nil, f)
        incEqChk:SetPoint("LEFT", incBkChk, "RIGHT", 3, 0)
        incEqChk:SetSize(104, 20)
        local eBox = CreateFrame("Frame", nil, incEqChk)
        eBox:SetPoint("LEFT", incEqChk, "LEFT", 0, 0)
        eBox:SetSize(15, 15)
        PS.StyleBox(eBox, 0.55, false)
        local emk = PS.MakeText(eBox, "B", 10.5, "GameFontNormalSmall")
        emk:SetPoint("CENTER", 0, 0)
        local elbl = PS.MakeText(incEqChk, "R", 11)
        elbl:SetPoint("LEFT", eBox, "RIGHT", 4, 0)
        elbl:SetText("Надетые")
        incEqChk.label = elbl
        incEqChk._box = eBox
        incEqChk._mk = emk
        incEqChk:SetScript("OnClick", function()
            AP:SetValdrisIncludeEquipped(not (AP:GetSetting("valdrisIncludeEquipped") == true))
        end)
        incEqChk:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Надетые вещи")
            ShowWornPreview(self.preview)
            GameTooltip:AddLine("Во время ковки ATP по очереди снимает вещи, улучшает их и надевает обратно. Оставьте свободную ячейку в обычной сумке.", 0.9, 0.9, 0.9, true)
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
        local mk = PS.MakeText(cBox, "B", 10.5, "GameFontNormalSmall")
        mk:SetPoint("CENTER", 0, 0)
        local lbl = PS.MakeText(autoChk, "R", 11)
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

    local function CanHandleValdrisAltClick(button)
        if not IsValdrisFrameOpen() or button ~= "LeftButton" or IsItemBankOpen() then return false end
        if not (type(IsAltKeyDown) == "function" and IsAltKeyDown()) then return false end
        if (type(IsControlKeyDown) == "function" and IsControlKeyDown()) or (type(IsShiftKeyDown) == "function" and IsShiftKeyDown()) then
            return false
        end
        if type(SpellIsTargeting) == "function" and SpellIsTargeting() then return false end
        if type(CursorHasItem) == "function" and CursorHasItem() then return false end
        return true
    end

    local function TryValdrisBagAltClick(self, button)
        if not CanHandleValdrisAltClick(button) then return false end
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
            AP.Chat("|cffffd200[Прогрессия]|r " .. tostring(reason))
        end
        return true
    end

    local function TryValdrisPaperDollAltClick(self, button)
        if not CanHandleValdrisAltClick(button) then return false end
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
            AP.Chat("|cffffd200[Прогрессия]|r " .. tostring(reason))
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
        ObserveNativeClick(ipf)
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
                    if vp.running then
                        AP:StopValdrisAutoUpgrade("closed")
                    end
                    if HasPendingMove() then
                        vpDrv:Show()
                        RefreshValdrisBar()
                        return
                    end
                    PurgeTransientValdrisKnownSkip()
                    vp.skip = {}
                    vp.skipItem = {}
                    vp.skipItemAny = {}
                    vp.sessionNoRule = {}
                    ResetTierCache()
                    vp.swapAttempts = {}
                    vp.staleSlotHits = {}
                    vp.unequipRetries = {}
                    vp.bankTakeRetries = {}
                    vp.endUnlockRetries = 0
                    vp.eqLockRetries = 0
                    vp.consecQueryTimeouts = 0
                    vp.bagForgeSyncExpectedAt = 0
                    vp.bankSpaceFull = false
                    vp.throttleStreak = 0
                    vp.throttleMargin = VALDRIS_DEFAULT_MARGIN
                    vp.throttleSec = AP:GetValdrisEffectiveDelay()
                    vp.doneCount = 0
                    vp.warmRetries = 0
                    vp.warmAttempts = {}
                    CapValdrisNextDoAt()
                    vp.barWarmCount = 0
                    vp.barWarmScheduled = false
                    vp.lastError = nil
                    ClearAllActions()
                    -- A hidden window cancels its own timers without recording a send.
                    if not AP.forgeMapLoaded then
                        AP.After(0.45, function()
                            if IsValdrisFrameOpen() and not AP.forgeMapLoaded and not vp.running then
                                RequestOpenRead("ACMSG_FORGE_SYNC")
                            end
                        end, "ap_vp_open_forge_sync")
                    end
                    if not vp.hello then
                        AP.After(0.90, function()
                            if IsValdrisFrameOpen() and not vp.hello and not vp.running then
                                RequestOpenRead("ACMSG_IPROG_SYNC")
                            end
                        end, "ap_vp_open_sync")
                    end
                    RefreshValdrisBar()
                    if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
                end)
                ipf:HookScript("OnHide", function()
                    vp.lastPicked = nil
                    if vpPicker then vpPicker:Hide() end
                    if vpSortMenu then vpSortMenu:Hide() end
                    AP:StopValdrisAutoUpgrade("closed")
                    if not AP.HasValdrisPendingOps(vp) then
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

    local function RefreshValdrisWindows()
        if not IsValdrisFrameOpen() or vp.running then return end
        RefreshValdrisBar()
        if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
    end

    local AfterOnce = AP.AfterOnce or AP.After
    RequestValdrisUiRefresh = function()
        if not IsValdrisFrameOpen() or vp.running or vp.batch then return end
        local remaining = (vp.lastBarUiAt or 0) + 0.08 - GetTime()
        if remaining > 0 and AfterOnce then
            AfterOnce(remaining, RefreshValdrisWindows, "ap_vp_ui_refresh")
        else
            if AP.Cancel then AP.Cancel("ap_vp_ui_refresh") end
            RefreshValdrisWindows()
        end
    end
    SS.valdrisRequestUiRefresh = RequestValdrisUiRefresh

    local function RefreshValdrisLive(ev, tag)
        if ev == "ATTUNE_UPDATED" or ev == "FORGE_UPDATED" then
            vp.sessionNoRule = {}
        end
        if type(tag) == "string" and tag:sub(1, 8) == "VALDRIS_" then return end
        if not IsValdrisFrameOpen() then return end
        if vp.running then
            RefreshValdrisRunningBtn()
            return
        end
        RequestValdrisUiRefresh()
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
            local okStep, errStep = pcall(AP.RunValdrisStep, AP)
            if not okStep then
                ClearAllActions()
                AP:StopValdrisAutoUpgrade("Ошибка шага: " .. tostring(errStep))
                return
            end
        end
        self._acc = (self._acc or 0) + (elapsed or 0)
        if self._acc < 0.03 then return end
        self._acc = 0
        if vp.batch then UpdateBatch(GetTime()) end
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
        if vp.deferredDo and (GetTime() - (vp.deferredDo.at or 0)) > 10 then
            vp.deferredDo = nil
        end
        if not vp.running and not vp.pendingRelocate and not vp.deferredDo then
            if vp.activeEquippedRestore then RestoreActiveEquippedItem() end
            if vp.activeBankReturn and GetValdrisWhisperWait(GetTime()) <= 0 then ReturnActiveBankItem() end
        end
        if vp.running then
            local now = GetTime()
            RefreshValdrisWhisperHold(now)
            if (now - (vp.lastBarUiAt or 0)) >= 0.10 then
                RefreshValdrisRunningBtn()
            end
        elseif not AP.HasValdrisPendingOps(vp) then
            if not IsValdrisFrameOpen() then vp.pauseEquipUntil = 0 end
            self:Hide()
        end
    end)

    SS.tryHookValdris()

    function AP:ResolveBagForgeTier(bag, slot, link, eid)
        return ResolveBagForge(bag, slot, eid, link)
    end
    function AP:ResolveEquipForgeTier(invSlot, link, eid)
        return ResolveEquipForge(invSlot, eid, link)
    end
    AP._ValdrisResolveBagForge = ResolveBagForge
    AP._ValdrisResolveEquipForge = ResolveEquipForge
    AP._ValdrisDefaultIcon = DEFAULT_PICK_ICON
    AP._ValdrisInvIdToLoc = INV_ID_TO_LOC
end

AP.ModuleLoaded("Valdris", 2)
