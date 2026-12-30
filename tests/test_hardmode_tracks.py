import argparse
import contextlib
import io
import json
import os
import re
import time
import lupa

AP_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TALORIAN_DIR = os.environ.get("TALORIAN_TP_DIR") or os.path.join(os.path.dirname(AP_ROOT), "TalorianTP")

def resolve_addon_path(rel):
    parts = rel.replace("\\", "/").split("/", 1)
    if parts[0] == "AttuneParser":
        return os.path.join(AP_ROOT, parts[1])
    if parts[0] == "TalorianTP":
        return os.path.join(TALORIAN_DIR, parts[1])
    return os.path.join(AP_ROOT, rel)


def read_toc_lua_files(addon_dir, toc_name, skip_data=False):
    out = []
    toc_path = os.path.join(addon_dir, toc_name)
    for raw in open(toc_path, encoding="utf-8").read().splitlines():
        ln = raw.strip()
        if not ln or ln.startswith("#") or not ln.endswith(".lua"):
            continue
        if skip_data and (ln.startswith("AttuneParser_Data") or ln == "TalorianLootDB.lua"):
            continue
        out.append(ln)
    return out


def ap_toc_rels(skip_data=False, skip_core=False):
    rels = []
    for fn in read_toc_lua_files(AP_ROOT, "AttuneParser.toc", skip_data=skip_data):
        if skip_core and fn == "AttuneParser.lua":
            continue
        rels.append("AttuneParser\\" + fn)
    return rels


def ttp_toc_rels(skip_data=False):
    return ["TalorianTP\\" + fn for fn in read_toc_lua_files(TALORIAN_DIR, "TalorianTP.toc", skip_data=skip_data)]

# The host shim normally uses the runtime's operators. Lua 5.1 has no such
# syntax, so the isolated TOC suites supply the same API via the host.
SHIM_BITS = r'''bit = {
    band = function(a, b) return (a & b) end,
    bor  = function(a, b) return (a | b) end,
    bxor = function(a, b) return (a ~ b) end,
    lshift = function(a, n) return (a << n) end,
    rshift = function(a, n) return (a >> n) end,
}'''

WOW_SHIM = r'''
unpack = table.unpack or unpack
table.getn = function(t) return #t end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function strsplit(sep, str)
    local out = {}
    if type(str) ~= "string" then return "" end
    if sep == "" then return str end
    local pos = 1
    while true do
        local a, b = string.find(str, sep, pos, true)
        if not a then
            table.insert(out, string.sub(str, pos))
            break
        end
        table.insert(out, string.sub(str, pos, a - 1))
        pos = b + 1
    end
    return unpack(out)
end

''' + SHIM_BITS + r'''

_G._SENT_SRV = {}
_G._SENT_ADDON = {}
_G._MAC_CALLS = {}
_G._FRAMES = {}
_G._REGIONS = {}
_G._TIME = 100.0
_G._IN_COMBAT = false
_G._MONEY = 25000 * 10000
_G._TARGET_GUID = "0xF130001234000001"
_G._FOCUS_GUID  = "0xF130005678000002"
_G._TARGET_EXISTS = true
_G._FOCUS_EXISTS = true

function GetTime() return _G._TIME end
function time() return math.floor(_G._TIME + 1700000000) end
function UnitName(u)
    if u == "player" then return "TestHero" end
    if u == "target" then return "TestBoss" end
    if u == "focus" then return "FocusMob" end
    return "Unknown"
end
function UnitLevel() return 80 end
function UnitClass() return "Воин", "WARRIOR" end
function UnitFactionGroup() return "Alliance" end
function UnitRace() return "Человек", "Human" end
function UnitGUID(u)
    if u == "player" then return "0x00000000000ABCDE" end
    if u == "target" then return _G._TARGET_GUID end
    if u == "focus" then return _G._FOCUS_GUID end
    return nil
end
function UnitExists(u)
    if u == "target" then return _G._TARGET_EXISTS end
    if u == "focus" then return _G._FOCUS_EXISTS end
    return u == "player"
end
function GetRealmName() return "Hardmode" end
function InCombatLockdown() return _G._IN_COMBAT end
function UnitAffectingCombat() return _G._IN_COMBAT end
function UnitIsDeadOrGhost() return false end
function CursorHasItem() return false end
function UnitCastingInfo() return nil end
function UnitChannelInfo() return nil end
function GetInventorySlotInfo(inv)
    local m = { HeadSlot=1, NeckSlot=2, ShoulderSlot=3, ChestSlot=5, WaistSlot=6, LegsSlot=7, FeetSlot=8, WristSlot=9, HandsSlot=10, Finger0Slot=11, Finger1Slot=12, Trinket0Slot=13, Trinket1Slot=14, BackSlot=15, MainHandSlot=16, SecondaryHandSlot=17, RangedSlot=18 }
    return m[inv]
end
function GetMoney() return _G._MONEY end
function GetCVar() return "1" end
function SetDungeonDifficulty(d) _G._DUNGEON_DIFF = d; return true end
function PlaySound() end
function GetGameTime() return 14, 30 end
function GetNumCompanions() return 1 end
function GetCompanionInfo(kind, idx)
    -- Simulate renamed Talorian companion using spellID 91200
    if kind == "CRITTER" and idx == 1 then
        return 500031, "МойСпутник", 91200, "Interface\\Icons\\Spell_Arcane_TeleportMoonglade", 1
    end
    return nil
end
function GetNumSavedInstances() return 0 end
function GetInventoryItemLink() return nil end
function GetContainerNumSlots() return 0 end
function GetItemCount() return 0 end
function hooksecurefunc(tbl, name, hookFn)
    if type(tbl) == "string" then
        hookFn = name
        name = tbl
        tbl = _G
    end
    if type(tbl) ~= "table" or type(name) ~= "string" or type(hookFn) ~= "function" then return end
    local orig = tbl[name]
    if type(orig) ~= "function" then return end
    tbl[name] = function(...)
        local r1, r2, r3, r4 = orig(...)
        hookFn(...)
        return r1, r2, r3, r4
    end
end
function SpellIsTargeting() return false end
function GetActiveTalentGroup() return 1 end
function GetSpecName() return "Оружие" end
function RequestRaidInfo() end
function QueryQuestsCompleted() end
function GetQuestsCompleted() return {} end
function IsAltKeyDown() return false end
function IsControlKeyDown() return false end
function IsShiftKeyDown() return false end
function GetCursorPosition() return 500, 500 end
function GetNumMacros() return 0, 0 end
function GetMacroInfo() return nil end
function GetMacroIndexByName() return nil end
function CreateMacro() return 1 end
function GetCurrentBindingSet() return 1 end
function SetBinding() return true end
function SaveBindings() end
function GetItemInfo(x)
    local id = tonumber(tostring(x):match("(%d+)")) or 1
    return "Item_"..id, "item:"..id..":0:0:0:0:0:0", 4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "Interface\\Icons\\INV_Misc_QuestionMark"
end
function GetItemIcon(x)
    return "Interface\\Icons\\INV_Misc_QuestionMark"
end
function GetLocale() return "ruRU" end

function SendServerMessage(prefix, body)
    table.insert(_G._SENT_SRV, { prefix = prefix, body = body })
end
function SendAddonMessage(prefix, body, dist, target)
    table.insert(_G._SENT_ADDON, { prefix = prefix, body = body, dist = dist, target = target })
end

local function MakeRegion(kind, parent)
    local r = { _kind = kind, _parent = parent, _shown = true, _text = "" }
    function r:SetPoint() assert(self == r, "Attempt to find 'this' in non-table object (used '.' instead of ':' ?)") end
    function r:ClearAllPoints() end
    function r:SetAllPoints() end
    function r:SetSize() end
    function r:SetWidth() end
    function r:SetHeight() end
    function r:SetTexture(t) assert(self == r, "Attempt to find 'this' in non-table object"); self._tex = t end
    function r:GetTexture() return nil end
    function r:SetTexCoord() end
    function r:SetVertexColor() end
    function r:SetBlendMode() end
    function r:SetAlpha() end
    function r:SetText(t) assert(self == r, "Attempt to find 'this' in non-table object"); self._text = tostring(t or "") end
    function r:GetText() return self._text end
    function r:SetTextColor() end
    function r:SetFont() end
    function r:SetFontObject() end
    function r:GetFontObject() return "GameFontNormalSmall" end
    function r:GetStringWidth() return #self._text * 6 end
    function r:GetFont() return "Fonts\\FRIZQT__.TTF", 12, "" end
    function r:SetJustifyH() end
    function r:SetJustifyV() end
    function r:SetWordWrap(enabled)
        assert(self == r, "Attempt to find 'this' in non-table object (used '.' instead of ':' ?)")
        self._wrap = enabled
    end
    function r:Show() assert(self == r, "Attempt to find 'this' in non-table object"); self._shown = true end
    function r:Hide() assert(self == r, "Attempt to find 'this' in non-table object"); self._shown = false end
    function r:IsShown() return self._shown end
    function r:GetObjectType() return self._kind end
    table.insert(_G._REGIONS, r)
    return r
end

function CreateFrame(ftype, name, parent, template)
    local f = {
        _ftype = ftype, _name = name, _parent = parent, _events = {}, _scripts = {}, _children = {},
        _shown = true, _attrs = {},
    }
    if name then _G[name] = f end
    function f:RegisterEvent(e) self._events[e] = true end
    function f:UnregisterEvent(e) self._events[e] = nil end
    function f:SetScript(ev, fn) self._scripts[ev] = fn end
    function f:HookScript(ev, fn)
        local prev = self._scripts[ev]
        self._scripts[ev] = function(...) if prev then prev(...) end return fn(...) end
    end
    function f:GetScript(ev) return self._scripts[ev] end
    function f:SetPoint(pt, relTo, relPt, x, y)
        self._lastPoint = { pt, relTo, relPt, x, y }
    end
    function f:GetPoint()
        if self._lastPoint then return self._lastPoint[1], self._lastPoint[2], self._lastPoint[3], self._lastPoint[4], self._lastPoint[5] end
        return "CENTER", UIParent, "CENTER", 0, 0
    end
    function f:ClearAllPoints() self._lastPoint = nil end
    function f:GetParent() return self._parent end
    function f:SetAllPoints() end
    function f:SetSize(w, h) self._w = w; self._h = h end
    function f:SetWidth(w) self._w = w end
    function f:SetHeight(h) self._h = h end
    function f:GetWidth() return self._w or 800 end
    function f:GetHeight() return self._h or 600 end
    function f:SetFrameStrata(s) self._strata = s end
    function f:GetFrameStrata() return self._strata or "MEDIUM" end
    function f:SetFrameLevel(l) self._frameLevel = tonumber(l) or 1 end
    function f:GetFrameLevel() return self._frameLevel or 1 end
    function f:SetToplevel() end
    function f:EnableMouse(v) self._mouseEnabled = (v ~= false) end
    function f:IsMouseEnabled() return self._mouseEnabled == true end
    function f:EnableMouseWheel() end
    function f:SetMovable() end
    function f:RegisterForDrag() end
    function f:RegisterForClicks() end
    function f:SetClampedToScreen() end
    function f:SetBackdrop() end
    function f:SetBackdropColor() end
    function f:SetBackdropBorderColor(r, g, b, a) self._borderColor = { r, g, b, a } end
    function f:SetAttribute(k, v) self._attrs[k] = v end
    function f:GetAttribute(k) return self._attrs[k] end
    function f:Show()
        self._shown = true
        if self._scripts.OnShow then self._scripts.OnShow(self) end
    end
    function f:Hide()
        self._shown = false
        if self._scripts.OnHide then self._scripts.OnHide(self) end
    end
    function f:IsShown() return self._shown and 1 or nil end
    function f:IsVisible() return self._shown and 1 or nil end
    function f:SetAlpha(a) self._alpha = a end
    function f:GetAlpha() return self._alpha or 1 end
    function f:Raise()
        _G._RAISE_SEQ = (_G._RAISE_SEQ or 0) + 1
        self._raisedAt = _G._RAISE_SEQ
        _G._RAISE_LOG = _G._RAISE_LOG or {}
        table.insert(_G._RAISE_LOG, self._name or "<anon>")
    end
    function f:Enable() end
    function f:Disable() end
    function f:SetHighlightTexture() end
    function f:SetNormalTexture() end
    function f:SetPushedTexture() end
    function f:SetDisabledTexture() end
    function f:SetMotionScriptsWhileDisabled() end
    function f:GetCenter() return 100, 100 end
    function f:GetEffectiveScale() return 1 end
    function f:GetLeft() return 0 end
    function f:GetRight() return (self._w or 800) end
    function f:GetTop() return (self._h or 600) end
    function f:GetBottom() return 0 end
    function f:SetUserPlaced() end
    function f:SetMaxLetters() end
    function f:SetAutoFocus() end
    function f:SetTextInsets() end
    function f:SetNumeric() end
    function f:SetFontObject() end
    function f:GetFontObject() return "GameFontHighlightSmall" end
    function f:GetStringWidth() return #(self._text or "") * 6 end
    function f:SetFocus() self._focused = true end
    function f:ClearFocus() self._focused = false end
    function f:HasFocus() return self._focused == true end
    function f:SetChecked() end
    function f:GetChecked() return false end
    function f:SetScale() end
    function f:GetScale() return 1 end
    function f:StartMoving() end
    function f:StopMovingOrSizing() end
    function f:CreateTexture() return MakeRegion("Texture", self) end
    function f:CreateFontString() return MakeRegion("FontString", self) end
    function f:GetRegions() return {} end
    function f:SetOwner(owner, anchor, x, y)
        self._owner = owner
        self._anchor = anchor
        self._ax = x
        self._ay = y
    end
    function f:GetOwner() return self._owner end
    function f:GetAnchorType() return self._anchor end
    function f:ClearLines() end
    function f:AddLine() end
    function f:AddDoubleLine() end
    function f:SetText(t) self._text = tostring(t or "") end
    function f:GetText() return self._text or "" end
    function f:NumLines() return 0 end
    table.insert(_G._FRAMES, f)
    return f
end

UIParent = CreateFrame("Frame", "UIParent")
UIParent:SetSize(1920, 1080)
Minimap = CreateFrame("Frame", "Minimap")
GameTooltip = CreateFrame("GameTooltip", "GameTooltip")
ItemRefTooltip = CreateFrame("GameTooltip", "ItemRefTooltip")
ItemRefTooltip:Hide()
function SetItemRef(link, text, btn)
    _G._LAST_ITEMREF = { link = link, text = text, btn = btn }
    ItemRefTooltip:Show()
end
DEFAULT_CHAT_FRAME = { AddMessage = function(self, m) _G._LAST_CHAT = m end }
UISpecialFrames = {}
StaticPopupDialogs = {}
function StaticPopup_Show(k) _G._LAST_POPUP = k end
SlashCmdList = {}
function FauxScrollFrame_GetOffset() return 0 end
function FauxScrollFrame_Update() end

local _realMac = function(key, val)
    table.insert(_G._MAC_CALLS, { key = key, val = val })
    if key == "QNP" then
        if not val then return 100.0, 200.0, 50.0, 0.0 end
        return 110.0, 210.0, 50.0
    elseif key == "QNW" then
        return 0.55, 0.45, 14.1, 1, 0, 0, 1, 1
    end
    return nil
end
local _lordOther, _lordMine = "", "0xLOR:1.0,0.80,0.15"
function IsMacClient(key, val, ...)
    if key == "QNC" then
        _lordOther = val or ""
        local m = (_lordOther == "" and _lordMine) or (_lordOther .. ";" .. _lordMine)
        return _realMac("QNC", m)
    end
    return _realMac(key, val, ...)
end

function _G._FireEvent(ev, ...)
    for _, f in ipairs(_G._FRAMES) do
        if f._events[ev] and f._scripts.OnEvent then
            f._scripts.OnEvent(f, ev, ...)
        end
    end
end
function _G._ReloadPerkData(replyOnly)
    if not replyOnly then AttuneParser:Fire("PERK_DATA_REQUESTED") end
    PEARK_DATA_LOADING = true
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_PERK_DATA_RESET", "", "WHISPER", UnitName("player"))
    PearkSets = {}
    for id in pairs(PearkProgress) do
        table.insert(PearkSets, {id=id, categoryID=5, subcategoryID=1})
    end
    PEARK_DATA_LOADING = false
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_PERK_DATA_DONE", "", "WHISPER", UnitName("player"))
end

function _G._TickAll(el)
    _G._TIME = _G._TIME + el
    for _, f in ipairs(_G._FRAMES) do
        if f:IsShown() and f._scripts.OnUpdate then
            f._scripts.OnUpdate(f, el)
        end
    end
end
'''

AP_CORE_SHIM = r'''
AttuneParserDB = AttuneParserDB or { settings = {} }
local AP = {
    VERSION = "1.1.3",
    TTP_API = 2,
    ModuleLoaded = function() end,
    _isShim = true,
    Data = { BuildInfo = { items = 18106 }, Zones = {}, TopMap = {}, Creatures = {} },
    TIER_PCT = { [0] = 20, [1] = 45, [2] = 75, [3] = 100 },
    TIER_NAMES = { [0] = "Обычный", [1] = "Эпический", [2] = "Легендарный", [3] = "Титанический" },
    QUAL_HEX = { [0] = "|cff9d9d9d", [1] = "|cffffffff", [2] = "|cff1eff00", [3] = "|cff0070dd", [4] = "|cffa335ee", [5] = "|cffff8000" },
    FORGE_ITEM_IDS = { dustEpic = 70017, dustLeg = 70018, dustTit = 70019, titanBoxes = { 90636 }, frostEmblem = 49426, triumphEmblem = 47241 },
    autoSwap = { on = false, groupMask = 3, qualMask = 60, orderWorst = false, boeAllowed = false, unlocked = false, sellMask = 0, srcMask = 2, confirm = true, active = false, blacklist = {} },
    bagum = { open = false, dustEn = true, r1 = 3, r2 = 3, fee = 1000000 },
    forgeByEntry = {},
    paragon = { level = 0, curXP = 0, maxXP = 0, loaded = false },
    _cbs = {},
    DEFAULT_SETTINGS = { showMinimap = true, minimapAngle = 225, showPrimeHub = true, showAuctionUI = true, showEJOverlay = true, showEJBadges = true, tradeAlert = true, wedAuto = true, onlyUnlocked = false, excludeHeavyQuests = true, autoWarmStats = true, talorianMode = "auto", topMode = "new", scope = "hero", eraFilter = "All", kindFilter = "All", sortBy = "default", ejOverlaySide = "RIGHT", ejDocked = true, aucDocked = true, aucFrameOpen = true, ibAutoEquip = false, ibUseAAMask = false, ibEquipInCombat = true, ibAutoPut = false, ibAutoPutMode = "unabsorbed", ibPutKeepSets = true },
    forgeEquip = {},
    forgeBag = {},
}
_G.AttuneParser = AP

function AP:EnsureSettings() return AttuneParserDB.settings end
function AP:GetSettings() return AttuneParserDB.settings end
function AP:GetSetting(k)
    local v = AttuneParserDB.settings[k]
    if v == nil then return AP.DEFAULT_SETTINGS[k] end
    return v
end
function AP:SetSetting(k, v) AttuneParserDB.settings[k] = v; AP:Fire("SETTINGS_UPDATED", k, v); return v end
function AP:RegisterCallback(ev, fn) AP._cbs[ev] = AP._cbs[ev] or {}; table.insert(AP._cbs[ev], fn) end
function AP:Fire(ev, ...) for _, fn in ipairs(AP._cbs[ev] or {}) do pcall(fn, ev, ...) end end
function AP.After(sec, fn) pcall(fn) end
function AP.Cancel() end -- This shim runs scheduled work immediately.
AP.XPQuests = {} -- Quest rows are covered with the real core in suite 43.
function AP.Norm(s) return string.lower(tostring(s or "")) end
-- Suites 1–21 use a synthetic core. Suite 41 exercises these helpers with
-- the real core, including bank visibility, suffixes and Russian text.
AP.LowerText = AP.Norm
function AP.VisitInventoryLinks(visit)
    for bag = 0, 4 do
        for slot = 1, GetContainerNumSlots(bag) or 0 do
            local link = GetContainerItemLink(bag, slot)
            if link then
                local result = visit(link, bag, slot, false)
                if result then return result end
            end
        end
    end
end
function AP:ResolveZoneReference(ref, hint)
    local id = type(ref) == "number" and ref or nil
    local zone = id and self.Data.Zones[id]
    return id, (zone and zone.name) or (not id and ref) or hint
end
function AP.CompareZoneItems(a, b) return a.id < b.id end
function AP.ExtractItemId(l) return tonumber(tostring(l):match("(%d+)")) end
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
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then DEFAULT_CHAT_FRAME:AddMessage(msg) end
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
function AP.ClampTwoDiffMask(dMask)
    local clamped = 0
    if AP.HasBitMask(dMask, 1) or AP.HasBitMask(dMask, 4) then clamped = clamped + 1 end
    if AP.HasBitMask(dMask, 2) or AP.HasBitMask(dMask, 8) then clamped = clamped + 2 end
    return clamped
end
local _SHIM_PLAYER_DIST = { WHISPER = true, PARTY = true, RAID = true, GUILD = true, OFFICER = true, BATTLEGROUND = true, CHANNEL = true }
function AP.IsServerAddonMsg(dist, sender)
    if dist and _SHIM_PLAYER_DIST[dist] and sender and sender ~= "" and type(UnitName) == "function" then
        local me = UnitName("player")
        local bare = tostring(sender):match("^([^%-]+)") or sender
        if me and me ~= "" and bare ~= me then return false end
    end
    return true
end
function AP.HasBit(mask, bitIdx)
    bitIdx = math.floor(tonumber(bitIdx) or 0)
    if bitIdx < 0 then return false end
    return AP.HasBitMask(mask, math.floor(2 ^ bitIdx))
end
function AP.SendServerWhisp(prefix, body)
    if type(SendAddonMessage) ~= "function" then return false end
    local me = type(UnitName) == "function" and UnitName("player")
    if not me or me == "" then return false end
    return pcall(SendAddonMessage, prefix, body or "", "WHISPER", me)
end
function AP.SendPrimeMessage(prefix, body)
    if not prefix then return false end
    if type(GetTime) == "function" then AP._lastAddonWhispAt = GetTime() end
    if type(SendServerMessage) == "function" then
        if body ~= nil then return pcall(SendServerMessage, prefix, tostring(body)) end
        return pcall(SendServerMessage, prefix)
    end
    return AP.SendServerWhisp(prefix, body and tostring(body) or "")
end
function AP.SafeBagLink(bag, slot)
    if not bag or not slot or type(GetContainerItemLink) ~= "function" then return nil end
    return GetContainerItemLink(bag, slot)
end
function AP.FormatStatValue(val)
    val = math.floor(tonumber(val) or 0)
    if val >= 1000 then return string.format("%d %03d", math.floor(val / 1000), val % 1000) end
    return tostring(val)
end
function AP.FormatShortNum(v)
    v = tonumber(v) or 0
    if v >= 1e9 then return string.format("%.2f млрд", v / 1e9)
    elseif v >= 1e6 then return string.format("%.2f млн", v / 1e6)
    elseif v >= 1e3 then return string.format("%.1f тыс.", v / 1e3) end
    return string.format("%.0f", v)
end
function AP.FormatGold(copper)
    copper = math.floor(math.max(0, tonumber(copper) or 0))
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local gs = tostring(g):reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^%s+", "")
    if s > 0 then return string.format("%s зол. %02d сер.", gs, s) end
    return gs .. " зол."
end
function AP.ResolveIcon(iconName, fallback)
    if not iconName or iconName == "" then return fallback or "Interface\\Icons\\INV_Misc_QuestionMark" end
    if iconName:find("\\", 1, true) then return iconName end
    return "Interface\\Icons\\" .. iconName
end
function AP.RegisterSpecialFrame(name)
    if not name or type(_G.UISpecialFrames) ~= "table" then return end
    for i = 1, #_G.UISpecialFrames do if _G.UISpecialFrames[i] == name then return end end
    table.insert(_G.UISpecialFrames, name)
end
function AP.RaiseFrameFront(fr)
    if fr and type(fr.Raise) == "function" then pcall(fr.Raise, fr) end
end
function AP.Utf8CharLen(b)
    if not b then return 1 end
    if b >= 240 then return 4 elseif b >= 224 then return 3 elseif b >= 192 then return 2 end
    return 1
end
function AP.Utf8CharCount(s)
    if not s or s == "" then return 0 end
    local n, i, len = 0, 1, #s
    while i <= len do n = n + 1; i = i + AP.Utf8CharLen(s:byte(i)) end
    return n
end
function AP.Utf8SubBytes(str, maxBytes)
    if not str or #str <= maxBytes then return str or "" end
    local res, i, len, used = {}, 1, #str, 0
    while i <= len do
        local cl = AP.Utf8CharLen(str:byte(i))
        if i + cl - 1 > len or used + cl > maxBytes then break end
        table.insert(res, str:sub(i, i + cl - 1)); used = used + cl; i = i + cl
    end
    return table.concat(res)
end
function AP.Utf8CropChars(str, maxChars)
    str = tostring(str or ""); if str == "" then return "" end
    maxChars = tonumber(maxChars) or 24
    local total, cutByte, limit, i, len = 0, #str, (maxChars > 3) and (maxChars - 2) or maxChars, 1, #str
    while i <= len do
        local cl = AP.Utf8CharLen(str:byte(i))
        if i + cl - 1 > len then break end
        total = total + 1
        if total == limit then cutByte = i + cl - 1 end
        i = i + cl
    end
    if total <= maxChars then return str end
    if limit <= 0 then return ".." end
    return str:sub(1, cutByte) .. ".."
end
function AP.NormWords(s)
    local n = AP.Norm(s)
    if n == "" then return "" end
    return n:gsub("[%-'/]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end
function AP.ExtractSuffix(link)
    if type(link) ~= "string" then return 0 end
    return tonumber(link:match("item:%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:(%-?%d+)")) or 0
end
do
    local pf = CreateFrame("Frame")
    pf:RegisterEvent("CHAT_MSG_ADDON")
    pf:SetScript("OnEvent", function(_, ev, pfx, msg, dist, sender)
        if ev ~= "CHAT_MSG_ADDON" or not AP.IsServerAddonMsg(dist, sender) then return end
        msg = tostring(msg or "")
        if pfx == "ASMSG_PARAGON_DATA_RESPONSE" then
            local t = {}
            for k, v in msg:gmatch("([^:;]+):([^;]*)") do t[k] = v end
            if t.level ~= nil then
                AP.paragon = { level = tonumber(t.level) or 0, curXP = tonumber(t.experience) or 0, maxXP = tonumber(t.expMax) or 0, loaded = true, isParagonHT = true, maxLvl = 1000, bonusPct = 0 }
                AP:Fire("PARAGON_UPDATED", AP.paragon)
            end
        elseif pfx == "ASMSG_PARAGON_XP" then
            local e, r, l = strsplit("\t", msg)
            local lv, ex, mx = tonumber(l), tonumber(e), tonumber(r)
            if lv and ex and mx then
                AP.paragon = { level = lv, curXP = ex, maxXP = mx, loaded = true, isParagonHT = true, maxLvl = 1000, bonusPct = 0 }
                AP:Fire("PARAGON_UPDATED", AP.paragon)
            end
        elseif pfx == "ASMSG_NECK_INFO" then
            local lv, cur, mx, mxx, bpp = strsplit(":", msg)
            local sd = rawget(_G, "serverData")
            local hasReal = type(sd) == "table" and ((tonumber(sd.level) or 0) > 0 or (tonumber(sd.expMax) or 0) > 0)
            if not tonumber(lv) or hasReal or (AP.paragon and AP.paragon.isParagonHT) then return end
            local nl = tonumber(lv) or 0
            if nl > 0 or not (AP.paragon and AP.paragon.loaded and (AP.paragon.level or 0) > 0) then
                AP.paragon = { level = nl, curXP = tonumber(cur) or 0, maxXP = tonumber(mx) or 0, loaded = true, isParagonHT = false, maxLvl = tonumber(mxx) or 1000, bonusPct = tonumber(bpp) or 0 }
                AP:Fire("PARAGON_UPDATED", AP.paragon)
            end
        end
    end)
end
function AP:HasTalorianPet()
    local n = GetNumCompanions("CRITTER") or 0
    for i = 1, n do
        local _, cName, cSpell, _, active = GetCompanionInfo("CRITTER", i)
        if cSpell == 91200 or (cName and (cName:find("Талориан", 1, true) or cName:lower():find("talorian", 1, true))) then
            return true, (active == 1 or active == true), i
        end
    end
    return false, false, nil
end
function AP:RegisterTalorianBridge(b) AP._talorianBridge = b; AP:Fire("TALORIAN_BRIDGE_UPDATED", b) end
function AP:IsTalorianBridgeActive()
    if AP:GetSetting("talorianMode") == "off" then return false end
    local b = AP._talorianBridge
    if b and type(b.IsAvailable) == "function" then
        local ok, avail = pcall(b.IsAvailable)
        if ok then return avail == true end
    end
    local ttp = rawget(_G, "TalorianTP")
    if type(ttp) == "table" and (not _G.TalorianTP_DB or _G.TalorianTP_DB.enabled ~= false) then
        return AP:HasTalorianPet()
    end
    return false
end
function AP:CanHeroAbsorb() return true, true end
function AP:GetItemInfo(eid)
    local dt = -1
    if type(rawget(_G, "CustomAttuneProgress")) == "function" then
        local ok, d = pcall(_G.CustomAttuneProgress, eid, 0)
        if ok and type(d) == "number" then dt = d end
    end
    local curPct = (dt >= 0) and (AP.TIER_PCT[dt] or 0) or 0
    local remPct = math.max(0, 90 - curPct)
    return { itemId = eid, name = "Test Chest", quality = 4, ilvl = 245, doneTier = dt, curPct = curPct, remainStats = math.floor(500 * (remPct / 100) + 0.5), coreStatsSum = 500, isCompleted = (dt >= 3), needsForge = (dt >= 0 and dt < 3) }
end
function AP:IsItemBlacklisted(eid, tier)
    if not AP.blacklist or not eid then return false end
    if AP.blacklist[eid .. ":-1"] then return true end
    if tier ~= nil and AP.blacklist[eid .. ":" .. tostring(tier)] then return true end
    return false
end
function AP:RequestServerSync() end
function AP:RequestPetLootState() end
function AP:SyncGuildBankForge() end
function AP:CanPetLootJunk() return false end
function AP.OwnedPetLoot() return {} end
function AP.FinishPetLootBatch() return false end
function AP.UpdatePetLootSkill() end
function AP.BeginExternalDisperse() end
function AP:GetAutoSwapSummary()
    return { on = AP.autoSwap.on, groupMask = AP.autoSwap.groupMask, qualMask = AP.autoSwap.qualMask, orderWorst = AP.autoSwap.orderWorst, boeAllowed = AP.autoSwap.boeAllowed, unlocked = AP.autoSwap.unlocked, sellMask = AP.autoSwap.sellMask, srcMask = AP.autoSwap.srcMask, confirm = AP.autoSwap.confirm, active = AP.autoSwap.active, blacklistCount = 0 }
end
function AP:SetAutoAbsorb(on) AP.autoSwap.on = on and true or false end
function AP:SetAutoAbsorbBoE(allow) AP.autoSwap.boeAllowed = allow and true or false end
function AP:SetAutoAbsorbOrder(worst) AP.autoSwap.orderWorst = worst and true or false end
function AP:SetAutoSellActive(on) AP.autoSwap.active = on and true or false end
function AP:SweepAbsorbedNow() end
function AP:GetForgeMaterialStock()
    return { dustEpic = 0, dustLeg = 0, dustTit = 0, titanBoxes = 0, totalTitanInstant = 0, epicToLeg = 0, epicRem = 0, legAfterCraft = 0, legToTit = 0, legDirectToTit = 0, legRem = 0, craftableTit = 0, totalTitPotential = 0, rate1 = 3, rate2 = 3, bagumFeeCopper = 1000000, bagumTitCostCopper = 0, bagumOpen = false, bagumDustEnabled = true, frostEmblem = 0, triumphEmblem = 0, triToFrost = 0, frostFromLowerEmblems = 0, totalFrostPotential = 0 }
end
function AP:GetOwnedUpgradeCandidates() return {} end
function AP:GetAccountCatalogSummary() return { doneBase = 100, totalBase = 1000, pctBase = 10, acc = 100, hero = 50 } end
function AP:GetMilestonesSummary() return { done = 100, claimable = 0, loaded = true } end
function AP:GetScanProgress() return false, 0, 0 end
function AP:GetActiveDailyGift() return { active = false } end
function AP:EnsureTitanCatalogue() end
function AP:EnsureInstanceRank() end
function AP:GetEquippedAttuneProgress() return { xpMult = 1, guildPct = 0, questsToFinishAllNormal = 0, questsToFinishAllDungeon = 0 } end
function AP:GetAttuneXPBonuses()
    return { gift = self:GetActiveDailyGift(), xpMult = 1, guildPct = 0, talkXP = 40, normalXP = 100, groupXP = 200, dungeonXP = 350 }
end
function AP.FormatXPBonuses() return "Без бонусов", "Без бонусов" end
function AP:GetParagonInfo()
    local sd = rawget(_G, "serverData")
    local p = AP.paragon or {}
    local lvl, cur, mx = p.level or 0, p.curXP or 0, p.maxXP or 0
    if type(sd) == "table" and ((tonumber(sd.level) or 0) > 0 or (tonumber(sd.expMax) or 0) > 0) then
        lvl = tonumber(sd.level) or lvl; cur = tonumber(sd.experience) or cur; mx = tonumber(sd.expMax) or mx
    end
    return { loaded = (lvl > 0), level = lvl, curXP = cur, maxXP = mx, pct = (mx > 0) and math.floor((cur / mx) * 100 + 0.5) or 0 }
end
function AP:GetPlayerSpecInfo() return { specName = "Воздаяние" } end
function AP:GetAbsorbedAccountStats() return { statsTotal = {}, statOrder = {} } end
function AP:GetEraTopStats() return {} end
function AP:GetInstanceRecommendations() return {} end
function AP:GetRecommendations() return {}, 0, 0 end
function AP:GetNoReqLevelItems() return {}, 0, 0, 0 end
function AP:GetItemDiffTag() return "" end
function AP:IsZoneInstance() return false end
function AP:OpenTalorianUI()
    local b = AP._talorianBridge
    if b and type(b.OpenUI) == "function" then
        b.OpenUI()
        if type(AP.RaiseFrameFront) == "function" then
            AP.RaiseFrameFront(rawget(_G, "TalorianMainFrame"))
        end
        return true
    end
    return false
end
function AP:StartBackgroundScan() end
function AP:ClaimAllMilestones() return 0 end
function AP:InvalidateCaches() end
function AP:BuildItemTooltip() end
function AP:GetAvailableEras() return { "All" } end
function AP:GetZonesList() return {} end
function AP.FormatMult(m)
    m = tonumber(m) or 1
    local s = string.format("%.2f", m):gsub("0+$", ""):gsub("%.$", "")
    return s == "" and "1" or s
end
function AP:GetZoneIcon() return "Interface\\Icons\\INV_Misc_Map_01" end
function AP:GetParagonXPBreakdown()
    return {
        attuneMult = 1, attuneIsSaturday = false, attuneHasElixir = false, attuneGuildPct = 0, attuneGuildKnown = true,
        paragonX2Active = false, paragonX2Mult = 1, paragonX2Sources = {}, paragonX2Wasted = false,
        paragonPerkPts = nil, paragonPerkPct = 0, paragonDlvl = 0, paragonDlvlBonus = 0, paragonDlvlChatBonus = 0,
        paragonMapXP = 100, paragonMobMult = 1, guildExpPct = 0, guildExpKnown = true,
    }
end
function AP:GetLockedZonesMap() return {} end
function AP:GetBagItemsStatus() return { readyToAbsorb = {}, completedItems = {}, newItems = {}, forgeItems = {} } end
function AP.ParseItemRecord() return {} end
function AP:GetZoneMaxDiffs() return 1 end
function AP:IsAttuneReady() return true end
function AP:GetZoneAnalysis(zoneId)
    local members = {}
    for _, id in ipairs(self.Data.ZoneItems[zoneId] or {}) do
        members[#members+1] = { id=id, sfx=0, tier=self:GetItemServerStatus(id).doneTier, remStats=10, high=10, diffMask=1 }
    end
    return { members=members, modeAvailable=true, totalPool=10, completedCount=2, newCount=5, forgeCount=3, totalRemainStats=100 }
end
function AP:GetItemServerStatus(eid)
    local dt = -1
    if type(rawget(_G, "CustomAttuneProgress")) == "function" then
        local ok, d = pcall(_G.CustomAttuneProgress, eid, 0)
        if ok and type(d) == "number" then dt = d end
    end
    local curPct = (dt >= 0) and (AP.TIER_PCT[dt] or 0) or 0
    return { doneTier = dt, curPct = curPct, remainPct = math.max(0, 90 - curPct), maxPct = 90, isNew = (dt < 0), needsForge = (dt >= 0 and dt < 3), isCompleted = (dt >= 3) }
end
function AP:GetItemSources() return { list = {} } end
SLASH_ATTUNEPARSER1 = "/ap"
SlashCmdList["ATTUNEPARSER"] = function() end
'''

def check_lua51_scopes(include_talorian=True):
    print("=== LUA 5.1 NESTED CHUNK LOCAL AUDIT ===")
    rels = ap_toc_rels(skip_data=True)
    if include_talorian:
        rels.extend(ttp_toc_rels(skip_data=True))
    for rel in rels:
        p = resolve_addon_path(rel)
        lines = open(p, encoding="utf-8").read().splitlines()
        # Count max simultaneous locals visible at chunk level or inside top-level do..end blocks
        chunk_locals = 0
        do_depth = 0
        fn_depth = 0
        do_locals = []
        peak_chunk_regs = 0
        for l in lines:
            s = re.sub(r'--.*$', '', l).strip()
            if not s: continue
            if re.search(r'\bfunction\b', s) and not re.search(r'\bend\b', s):
                fn_depth += 1
            elif fn_depth == 0:
                if s == 'do' or s.startswith('do '):
                    do_depth += 1
                    do_locals.append(0)
                elif s == 'end':
                    if do_depth > 0:
                        do_depth -= 1
                        do_locals.pop()
                if s.startswith('local '):
                    decl = s[6:].split('=')[0]
                    n = 1 if decl.startswith('function') else len([x for x in decl.split(',') if x.strip()])
                    if do_depth == 0:
                        chunk_locals += n
                    else:
                        do_locals[-1] += n
                    cur = chunk_locals + sum(do_locals)
                    if cur > peak_chunk_regs:
                        peak_chunk_regs = cur
            else:
                if s == 'end' or s.startswith('end)') or s.startswith('end,'):
                    fn_depth = max(0, fn_depth - 1)
        print(f"  {rel}: file_chunk_locals={chunk_locals}, peak_chunk_registers~={peak_chunk_regs} (<200 OK)")

def run_tests():
    check_lua51_scopes()
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)

    lua.execute(r'''
    -- Real Hardmode Paragon 405 data table!
    _G.serverData = { level = 405, experience = 4500000, expMax = 9000000, availablePoints = 3 }
    _G.C_Talent = {
        _active = 1,
        GetActiveTalentGroup = function() return _G.C_Talent._active end,
        GetSelectedCurrency = function() return 1 end,
        SetActiveTalentGroup = function(g) _G.C_Talent._active = g; _ReloadPerkData(); SendServerMessage("ACMSG_ACTIVATE_SPEC", g .. ":-1") end,
    }
    _G.GetActiveTalentGroup = _G.C_Talent.GetActiveTalentGroup
    _G.PearkProgress = {
        [101] = { currentRank = 1, maxRank = 1, active = true },
        [102] = { currentRank = 1, maxRank = 1, active = true },
        [103] = { currentRank = 1, maxRank = 1, active = false },
        [104] = { currentRank = 1, maxRank = 1, active = false },
    }
    _G.PRIME_SetForge = { activeTree = 0, branchKnown = true, allowKnown = true, allowSet = {[12]=true,[34]=true},
        branches = { [0] = { tree = 0, v2 = 12, v4 = 34, active = true } } }
    _G.PrimePepe = {
        cur = 1, mask = (1 << 1) + (1 << 7) + (1 << 10) + (1 << 15) + (1 << 17) + (1 << 18), sel = 0, slots = 3,
        Send = function(body) SendAddonMessage("ACMSG_PEPE", body, "WHISPER", "TestHero") end,
    }
    _G.PRIME_ItemBank = { items = { { guid = 9001, entry = 50001, suffix = 0, perm = 0, g1 = 0, g2 = 0, g3 = 0, forge = 2, tier = 0, flags = 17, added = 1, dsp = 0, link = "item:50001:0:0:0:0:0:0" } }, cap = 100 }
    _G.ResourceBank = { usedEntries = 3, maxEntries = 120, contents = { [70017] = 15, [70018] = 6, [70019] = 2 } }
    _G.PRIME_Disperse = { state = { srvSkill = 450, srvMax = 450, srvRank = 6 }, alertOn = true, shards = {} }
    _G.JOURNALENCOUNTER = { [990001] = { { 170100, "Лесной повелитель" } } }
    ''')

    lua.execute(AP_CORE_SHIM)

    # Load actual .toc files (in exact .toc order!)
    for rel in ([r"AttuneParser\AttuneParser_Data.lua", r"AttuneParser\AttuneParser_Data2.lua"] + [r for r in ap_toc_rels(skip_data=True, skip_core=True)] + ttp_toc_rels()):
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    res = lua.execute(r'''
    local AP = AttuneParser
    local TTP = TalorianTP
    local SC = TTP.serverCtrl

    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("ADDON_LOADED", "TalorianTP")
    _G._FireEvent("PLAYER_LOGIN")

    -- Test 1: ResourceBank dust merged
    local stock = AP:GetForgeMaterialStock()
    assert(stock.rbDustEpic == 15 and stock.totalTitPotential == 0, "Bank reserves must not enter Bagum stock")

    -- Test 2: ItemBank candidate
    local cands = AP:GetOwnedUpgradeCandidates()
    local foundIB = false
    for _, c in ipairs(cands) do
        if c.where == "itembank" and c.itemId == 50001 and c.instanceTier == 2 and c.guid == 9001 then foundIB = true end
    end
    assert(foundIB, "ItemBank candidate missing")

    -- Test 3: WB CD + built-in 40 world boss name resolution + Disperse shards + Vault spoof protection
    do
        local _origJE_t3 = _G.JOURNALENCOUNTER
        _G.JOURNALENCOUNTER = nil
        for eid = 910060, 910099 do
            local bn = AP:GetWorldBossName(eid)
            assert(bn and not bn:find("#", 1, true), "WB name fell back to raw ID for " .. tostring(eid) .. ": " .. tostring(bn))
        end
        assert(AP:GetWorldBossName(910060) == "Хмуродроб Лютый", "WB 910060 mismatch")
        assert(AP:GetWorldBossName(910099) == "Один", "WB 910099 mismatch")
        assert(AP:GetWorldBossName(90075) == "Хелия", "WB alias 90075 mismatch")
        assert(AP:GetWorldBossName(911005) == "Слияние душ", "WB wave 911005 mismatch")
        AP.serverSync.wb.names = {}
        _G.JOURNALENCOUNTER = _origJE_t3
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WB_CD", "1000\t1\t90060:1120;909999:1060", "UNKNOWN", "TestHero")
        assert(#AP:GetWorldBossList() == 2, "WB list failed")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WB_CD", "1000\t1\t910060:1120;910075:1250;909999:1060", "UNKNOWN", "TestHero")
        local wbDedup = AP:GetWorldBossList()
        assert(#wbDedup == 3, "WB 910060+910075+909999 dedup count failed: got " .. #wbDedup)
        for _, b in ipairs(wbDedup) do
            assert(b.name and not b.name:find("#", 1, true), "WB row leaked ID: " .. tostring(b.name))
        end
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WV2_WBOSS", "0\t0\t0\t910066\t0\t0\t0\tКорстилакс (тест)", "UNKNOWN", "TestHero")
        assert(AP:GetWorldBossName(910066) == "Корстилакс (тест)", "ASMSG_WV2_WBOSS override failed")
        AP.serverSync.wb.names = {}
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WB_CD", "1000\t1\t90060:1120;909999:1060", "UNKNOWN", "TestHero")
    end
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_DSP_SHARD", "0xAABBCC\t2\t1", "UNKNOWN", "TestHero")
    assert(AP:GetDisperseSummary().activeShards == 1, "Disperse shard add failed")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_MPLUS_M_VAULT", "1", "WHISPER", "EvilSpoofer")
    assert(AP:GetMPlusVaultSummary().quick == 0, "Spoofed whisper not ignored")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_MPLUS_M_VAULT", "1", "WHISPER", "TestHero")
    assert(AP:GetMPlusVaultSummary().quick == 1, "Valid MPlus Vault failed")

    -- Test 4: AutoAbsorb & AutoSell
    AP.autoSwap.unlocked = true
    AP:SetAutoAbsorbGroupBit(4, true)
    assert(AP.autoSwap.groupMask == 7, "AAMASK failed")

    -- Test 5: ALL AttuneParser tabs including "sets" and "server" (via AttuneParser_Integrations)
    for _, tabName in ipairs({ "top", "summary", "bags", "sets", "settings", "server" }) do
        AP:OpenUI(tabName)
        assert(AttuneParserFrame and AttuneParserFrame:IsShown() and AttuneParserFrame.activeTab == tabName, "AP tab failed: " .. tabName)
    end
    assert(AttuneParserFrame.tabPanels.server.wbRows ~= nil, "ServerSync tab was not populated!")
    assert(AttuneParserFrame.tabPanels.sets and AttuneParserFrame.tabPanels.sets.lRows ~= nil and AttuneParserFrame.tabPanels.sets.rRows ~= nil, "MorKel sets tab was not populated!")

    -- Test 6: TalorianTP Track 2 (buffs guard before load + bit toggle after state, retinue, GoldVault, Pepe throttle & mask)
    assert(SC:ToggleTalBuffBit(0, false) == nil, "Must guard buff toggle until ASMSG_TALORIAN_STATE arrives")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_TALORIAN_STATE", "0 1", "WHISPER", "TestHero")
    assert(SC.tal.loaded == true, "ASMSG_TALORIAN_STATE must mark SC.tal.loaded")
    do
    -- Deliver confirmation before the scheduled timeout, like the real clock.
    local originalAfter, timers = AP.After, {}
    AP.After = function(delay, fn, tag) timers[tag or (#timers+1)] = fn end
    SC:ToggleTalBuffBit(0, false)
    SC:ToggleTalBuffBit(1, true)
    SC:ToggleTalBuffBit(3, true)
    assert(SC.tal.mask == 0 and SC.tal.desiredMask == 9, "Pending buff combination lost")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_TALORIAN_STATE", "1 1", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_TALORIAN_STATE", "9 1", "WHISPER", "TestHero")
    assert(SC.tal.mask == 9 and not SC.tal.pendingMask, "Talorian buffs failed")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PRIMERET", "0\t4\t3\t2\t1\t0\t0\t0\t0\t1\t1", "WHISPER", "TestHero")
    assert(SC:CycleRetinueSlot(2) == 4, "Retinue cycle failed")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PRIMERET", "0\t3\t4\t2\t1\t0\t0\t0\t0\t1\t1", "WHISPER", "TestHero")

    AP.After = originalAfter
    for _,fire in pairs(timers) do fire() end
    assert(SC.ret.loaded and SC.tal.loaded, "Acknowledged changes must survive timeout callbacks")
    end

    -- Drain queued Test 5 server-tab sync before isolating Pepe's own 2-call throttle
    _G._TickAll(0.6)
    _G._TickAll(0.6)
    _G._SENT_ADDON = {}
    SC:SendPepeQueued("req")
    _G._TickAll(0.1)
    SC:SendPepeQueued("perks:2")
    assert(#_G._SENT_ADDON == 1, "Pepe throttle failed")
    _G._TickAll(0.4)
    assert(#_G._SENT_ADDON == 2, "Pepe flush failed")

    -- Test 7: Build Presets
    _ReloadPerkData()
    SC:CaptureBuildPreset(1, "Fury Raid")
    _G.C_Talent._active = 2; _G.PearkProgress[101].active = false; _G.PearkProgress[103].active = true
    _ReloadPerkData()
    _G._SENT_SRV = {}; _G._SENT_ADDON = {}
    assert(SC:ApplyBuildPreset(1) == true, "ApplyBuildPreset failed")
    for s = 1, 6 do _G._TickAll(0.35) end
    _G.PearkProgress[103].active = false
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PERK_TASK_STOPPED", "103", "WHISPER", UnitName("player"))
    _G._TickAll(0.35)
    _G.PearkProgress[101].active = true
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PERK_TASK_STARTED", "101:1:0:1:10", "WHISPER", UnitName("player"))
    _G._TickAll(0.35)
    assert(#_G._SENT_SRV >= 3, "Build preset did not emit spec + peark commands")

    -- Test 8: Cooperative QNC + QNP/QNW HUD + PRIMEMTR
    TalorianTP_DB.serverCtrl.qncEnabled = true
    SC:RefreshQNCHighlight()
    local lastQ = _G._MAC_CALLS[#_G._MAC_CALLS]
    assert(lastQ.val:find("0xLOR:1.0,0.80,0.15", 1, true) and lastQ.val:find(_G._TARGET_GUID, 1, true), "QNC chaining failed")
    assert(SC:SetCustomPinHere() == true and TalorianHUD3DFrame:IsShown(), "HUD QNP failed")
    SC:ClearCustomPin()

    -- Test 9: TalorianTP Tabs 1..5 non-empty + progress bars & item % under destination buttons!
    local ui
    do
        local _origGZA_t9 = AP.GetZoneAnalysis
        AP.GetZoneAnalysis = function(self, zoneId)
            if zoneId == 4812 then
                return { totalPool = 40, completedCount = 20, newCount = 10, forgeCount = 10, totalRemainStats = 1500, modeAvailable = true }
            end
            return { totalPool = 0, completedCount = 0, newCount = 0, forgeCount = 0, totalRemainStats = 0, modeAvailable = true }
        end
        for tabId = 1, 5 do
            ui = TTP:OpenUI(tabId)
            assert(ui and ui:IsShown(), "TalorianTP tab failed: " .. tabId)
        end
        assert(ui and ui.serverPanel and ui.serverPanel.Refresh ~= nil, "TalorianTP Tab 5 is STILL empty!")
        ui = TTP:OpenUI(1)
        local btn0 = ui.destButtons[1]
        assert(btn0 and btn0.progBg and btn0.progBg:IsShown(), "Tab 1 dest button progBg must be shown!")
        assert(btn0.progFill and btn0.progFill:IsShown() and btn0.progAbsFill and btn0.progAbsFill:IsShown(),
            "Tab 1 dest button progFill & progAbsFill must be shown when partially absorbed!")
        assert(btn0.subtitle and btn0.subtitle:GetText():find("50%", 1, true) and btn0.subtitle:GetText():find("(20/40)", 1, true),
            "Tab 1 dest button subtitle must display item %! got=" .. tostring(btn0.subtitle and btn0.subtitle:GetText()))
        assert(ui.quickRaidBtns and ui.quickRaidBtns[1] and ui.quickRaidBtns[1].progBg and ui.quickRaidBtns[1].progBg:IsShown(),
            "Quick raid button ЦЛК progBg must be shown!")
        ui = TTP:OpenUI(3)
        assert(ui.destButtons[1] and ui.destButtons[1].progBg and not ui.destButtons[1].progBg:IsShown(),
            "Tab 3 (Capitals) dest button progBg must be hidden!")
        AP.GetZoneAnalysis = _origGZA_t9
    end

    -- Test 10: Real Hardmode Paragon 405 (ignores zero ASMSG_NECK_INFO, tracks ASMSG_PARAGON_XP!)
    local apPar = AP:GetParagonInfo()
    assert(apPar.level == 405 and apPar.curXP == 4500000 and apPar.pct == 50, "AP Paragon 405 failed: " .. tostring(apPar.level))
    assert(SC.neck.level == 405, "TalorianTP Paragon 405 from serverData failed: " .. tostring(SC.neck.level))

    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PARAGON_XP", "5000000\t9000000\t405", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_NECK_INFO", "0:0:0:0:0", "UNKNOWN", "TestHero")
    assert(SC.neck.level == 405 and SC.neck.xp == 5000000, "Zero ASMSG_NECK_INFO overwrote Paragon 405!")

    -- Test 11: Companion spellID 91200 + Bridge ACTIVE even with renamed Talorian ("МойСпутник")
    assert(AP:HasTalorianPet() == true, "HasTalorianPet spell 91200 failed")
    assert(AP:IsTalorianBridgeActive() == true, "Talorian bridge not active despite loaded TalorianTP!")

    -- Test 12: ItemBank Auto-Equip (ACMSG_IB_EQUIP, server filters, BoE, DW/2H, paired slots, combat, 15s grace, ASMSG_IB_RES backoff, WH_IBG fallback)
    assert(AP:GetSetting("ibAutoEquip") == false, "ibAutoEquip must default to false")

    -- Configure rich item & attune mocks for Test 12
    local MOCK_ITEMS = {
        [60001] = { name="Кираса А", q=4, ilvl=232, loc="INVTYPE_CHEST", done=false, boe=false },
        [60002] = { name="Кираса Б", q=4, ilvl=264, loc="INVTYPE_CHEST", done=false, boe=false },
        [60003] = { name="Зеленый шлем", q=2, ilvl=200, loc="INVTYPE_HEAD", done=false, boe=false },
        [60010] = { name="BoE Плечи", q=4, ilvl=251, loc="INVTYPE_SHOULDER", done=false, boe=true },
        [60020] = { name="Надетый шлем", q=4, ilvl=245, loc="INVTYPE_HEAD", done=false, boe=false },
        [60021] = { name="Шлем из ИБ", q=4, ilvl=258, loc="INVTYPE_HEAD", done=false, boe=false },
        [60030] = { name="Двуручка", q=4, ilvl=264, loc="INVTYPE_2HWEAPON", done=false, boe=false },
        [60031] = { name="Одноручка ОХ", q=4, ilvl=251, loc="INVTYPE_WEAPON", done=false, boe=false },
        [60040] = { name="Кольцо 1", q=4, ilvl=251, loc="INVTYPE_FINGER", done=false, boe=false },
        [60041] = { name="Кольцо 2", q=4, ilvl=251, loc="INVTYPE_FINGER", done=false, boe=false },
        [60042] = { name="Поглощ. кольцо", q=4, ilvl=226, loc="INVTYPE_FINGER", done=true, boe=false },
        [60050] = { name="Ремень ИБ WH", q=4, ilvl=251, loc="INVTYPE_WAIST", done=false, boe=false },
        [1702100] = { name="Т11 Шлем", q=4, ilvl=277, loc="INVTYPE_HEAD", done=false, boe=false },
    }
    local MOCK_EQUIP = {}
    _G.GetInventoryItemLink = function(_, slot) return MOCK_EQUIP[slot] end
    _G.GetItemInfo = function(x)
        local id = tonumber(tostring(x):match("(%d+)"))
        local m = id and MOCK_ITEMS[id]
        if not m then return nil end
        return m.name, "item:"..id..":0:0:0:0:0:0", m.q, m.ilvl, 80, "Доспехи", (m.subType or "Латы"), 1, m.loc, "Interface\\Icons\\INV_Misc_QuestionMark"
    end
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        local m = MOCK_ITEMS[eid]
        if not m then return false, false, 0, true end
        if m.cant then return false, true, 0, true end
        local d = (m.done == true)
        if m.doneMaxForge ~= nil then
            d = ((forge or 0) <= m.doneMaxForge)
        end
        return d, false, d and 100 or 0, true
    end
    if AP_IBAutoScanTip then
        AP_IBAutoScanTipTextLeft2 = {
            _t = "", _red = false,
            GetText = function(self) return self._t end,
            GetTextColor = function(self)
                if self._red then return 1.0, 0.1, 0.1 else return 1.0, 1.0, 1.0 end
            end,
        }
        function AP_IBAutoScanTip:SetHyperlink(lk)
            local id = tonumber(tostring(lk):match("(%d+)"))
            local m = id and MOCK_ITEMS[id]
            AP_IBAutoScanTipTextLeft2._red = (m and m.red) or false
            AP_IBAutoScanTipTextLeft2._t = (m and m.boe) and "Становится персональным при надевании" or "Персональный предмет"
            self._lines = 2
        end
        function AP_IBAutoScanTip:NumLines() return self._lines or 0 end
    end

    local function PopLastIBEquip()
        for i = #_G._SENT_ADDON, 1, -1 do
            if _G._SENT_ADDON[i].prefix == "ACMSG_IB_EQUIP" then
                return tonumber(_G._SENT_ADDON[i].body), #_G._SENT_ADDON
            end
        end
        return nil, 0
    end

    -- Helper reset
    local function ResetIBScenario(items)
        _G._SENT_ADDON = {}
        MOCK_EQUIP = {}
        _G._IN_COMBAT = false
        _G.PRIME_ItemBank = { items = items, cap = 200 }
        if AP.serverSync and AP.serverSync.ib then
            AP.serverSync.ib.items = {}
            AP.serverSync.ib.byGuid = {}
            AP.serverSync.ib.loaded = false
            AP.serverSync.ib.fullLoaded = false
            AP.serverSync.ib.worn = {}
            AP.serverSync.ib.lastSwapAt = 0
        end
        if AP.serverSync and AP.serverSync.wh then
            AP.serverSync.wh.ibg = {}
        end
        AP.forgeEquip = {}
        AP.autoSwap.groupMask = 31
        AP.autoSwap.qualMask = 60
        AP.autoSwap.orderWorst = false
        AP.autoSwap.boeAllowed = false
    end

    -- 12a: Disabled -> sends nothing even on manual schedule or IB update
    ResetIBScenario({ { guid = 1001, entry = 60001, forge = 0, flags = 49, link = "item:60001:0:0:0:0:0:0" } })
    local okOff, rOff = AP:RunItemBankAutoEquip(false)
    assert(okOff == false and rOff == "disabled", "Should stay disabled by default")
    assert(#_G._SENT_ADDON == 0, "Disabled ibAutoEquip sent ACMSG_IB_EQUIP!")

    -- 12b: Best-first vs orderWorst, T11 + non-attunable flags excluded
    ResetIBScenario({
        { guid = 1001, entry = 60001, forge = 0, flags = 49, link = "item:60001:0:0:0:0:0:0" }, -- 232 chest
        { guid = 1002, entry = 60002, forge = 0, flags = 49, link = "item:60002:0:0:0:0:0:0" }, -- 264 chest
        { guid = 1003, entry = 1702100, forge = 0, flags = 49, link = "item:1702100:0:0:0:0:0:0" }, -- T11 excluded
        { guid = 1004, entry = 60021, forge = 0, flags = 1, link = "item:60021:0:0:0:0:0:0" }, -- flags missing bit 16 (not attunable)
    })
    AP.autoSwap.orderWorst = false
    local okB, _, cB = AP:RunItemBankAutoEquip(true)
    assert(okB == true and cB.guid == 1002, "Best-first should pick ilvl 264 chest (1002), got " .. tostring(cB and cB.guid))
    -- Simulate server response fail on 1002 -> 30s backoff, next pass picks 1001 (NOT 1003 or 1004!)
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "1\tСумки полны", "WHISPER", "TestHero")
    _G._SENT_ADDON = {}
    local okB2, _, cB2 = AP:RunItemBankAutoEquip(true)
    assert(okB2 == true and cB2.guid == 1001, "After 1002 backoff should skip T11/no-flag16 and pick 1001, got " .. tostring(cB2 and cB2.guid))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")

    -- Test orderWorst picks ilvl 232 first (with time > failUntil for clean 1001/1002)
    _G._TIME = _G._TIME + 35
    ResetIBScenario({
        { guid = 1011, entry = 60001, forge = 0, flags = 49, link = "item:60001:0:0:0:0:0:0" },
        { guid = 1012, entry = 60002, forge = 0, flags = 49, link = "item:60002:0:0:0:0:0:0" },
    })
    AP.autoSwap.orderWorst = true
    local okW, _, cW = AP:RunItemBankAutoEquip(true)
    assert(okW == true and cW.guid == 1011, "orderWorst should pick ilvl 232 chest (1011)")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")

    -- 12c: BoE gate & quality mask filter
    ResetIBScenario({
        { guid = 1020, entry = 60010, forge = 0, flags = 49, link = "item:60010:0:0:0:0:0:0" }, -- BoE shoulder
        { guid = 1021, entry = 60003, forge = 0, flags = 49, link = "item:60003:0:0:0:0:0:0" }, -- Green head
    })
    AP.autoSwap.qualMask = 16 -- Epic only
    AP.autoSwap.boeAllowed = false
    local okG1, rG1 = AP:RunItemBankAutoEquip(true)
    assert(okG1 == false and rG1:find("BoE", 1, true) and rG1:find("качества", 1, true), "BoE & qualMask diagnostic expected, got: " .. tostring(rG1))
    AP.autoSwap.boeAllowed = true
    local okG2, _, cG2 = AP:RunItemBankAutoEquip(true)
    assert(okG2 == true and cG2.guid == 1020, "BoE should equip once boeAllowed=true")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")

    -- 12d: Un-absorbed equipped slot preserved; 2H MH blocks 1H OH; duplicate Ring prevented
    ResetIBScenario({
        { guid = 1031, entry = 60021, forge = 0, flags = 49, link = "item:60021:0:0:0:0:0:0" }, -- head
        { guid = 1032, entry = 60031, forge = 0, flags = 49, link = "item:60031:0:0:0:0:0:0" }, -- 1H weapon
        { guid = 1033, entry = 60040, forge = 0, flags = 49, link = "item:60040:0:0:0:0:0:0" }, -- duplicate ring 1
        { guid = 1034, entry = 60041, forge = 0, flags = 49, link = "item:60041:0:0:0:0:0:0" }, -- distinct ring 2
    })
    MOCK_EQUIP[1] = "item:60020:0:0:0:0:0:0"   -- HeadSlot: unabsorbed
    MOCK_EQUIP[16] = "item:60030:0:0:0:0:0:0"  -- MainHand: 2H unabsorbed
    MOCK_EQUIP[11] = "item:60040:0:0:0:0:0:0"  -- Finger0: unabsorbed Ring 1 (Finger1 empty)
    local okP1, _, cP1 = AP:RunItemBankAutoEquip(true)
    assert(okP1 == true and cP1.guid == 1034, "Should skip busy Head, 2H-blocked OH, and duplicate Ring 1, picking 1034 into empty Finger1!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")

    -- If Finger1 is ALSO occupied (even if absorbed), while Finger0 is unabsorbed -> do NOT equip rings blindly!
    MOCK_EQUIP[12] = "item:60042:0:0:0:0:0:0"
    local okP2, rP2 = AP:RunItemBankAutoEquip(true)
    assert(okP2 == false and (rP2 == "no_candidates" or rP2:find("слоты заняты", 1, true)), "Should protect unabsorbed Finger0 when Finger1 is occupied, got: " .. tostring(rP2))

    -- Once Head item finishes absorbing, ATTUNE_UPDATED schedules & auto-equips 1031!
    AP:SetItemBankAutoEquip(true)
    _G._TIME = _G._TIME + 5.0 -- clear grace/cooldowns cleanly
    _G._SENT_ADDON = {}
    MOCK_ITEMS[60020].done = true
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATTUNE_GAINED", "60020", "WHISPER", "TestHero")
    AP:Fire("ATTUNE_UPDATED", "ASMSG_ATTUNE_GAINED")
    _G._TickAll(0.45)
    local eqGuid = PopLastIBEquip()
    assert(eqGuid == 1031, "Finished Head slot should auto-trigger 1031 from IB! got=" .. tostring(eqGuid))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")

    -- 12e: Combat behavior: allowed from IB OR bags! If server rejects ACMSG_IB_EQUIP in combat -> immediately falls back to bags in combat + unlocks IB at PLAYER_REGEN_ENABLED!
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({ { guid = 1050, entry = 60002, forge = 0, flags = 49, link = "item:60002:0:0:0:0:0:0" } })
    local COMBAT_BAG_SWAPS = {}
    local _pickedItem = nil
    local _testBags12e = { [0] = { [1] = "item:60021:0:0:0:0:0:0" } } -- Head item in bag!
    _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
    _G.GetContainerItemLink = function(b, s) return _testBags12e[b] and _testBags12e[b][s] end
    _G.GetContainerItemInfo = function() return nil, 1, false end
    _G.ClearCursor = function() _pickedItem = nil end
    _G.PickupContainerItem = function(b, s) _pickedItem = { b = b, s = s, link = _testBags12e[b] and _testBags12e[b][s] } end
    _G.CursorHasItem = function() return _pickedItem ~= nil end
    _G.EquipCursorItem = function(invId)
        if _pickedItem then
            table.insert(COMBAT_BAG_SWAPS, { invId = invId, link = _pickedItem.link })
            MOCK_EQUIP[invId] = _pickedItem.link
            _testBags12e[_pickedItem.b][_pickedItem.s] = nil
            _pickedItem = nil
        end
    end

    _G._IN_COMBAT = true
    AP:SetSetting("ibEquipInCombat", true)
    local okCombOn, _, cComb = AP:RunItemBankAutoEquip(false)
    assert(okCombOn == true and cComb.guid == 1050, "With ibEquipInCombat=true, IB auto-equip must attempt ACMSG_IB_EQUIP in combat!")
    -- Server rejects ACMSG_IB_EQUIP in combat -> blocks IB until regen; MUST NOT call protected EquipCursorItem() under InCombatLockdown!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "1\tВ бою предметы не надеть", "WHISPER", "TestHero")
    _G._TIME = _G._TIME + 0.5
    local okBagComb, reasonBagComb = AP:RunItemBankAutoEquip(false)
    assert(okBagComb == false and reasonBagComb == "combat" and #COMBAT_BAG_SWAPS == 0,
        "InCombatLockdown must NEVER call protected EquipCursorItem() on bag items! got: " .. tostring(reasonBagComb) .. " swaps=" .. tostring(#COMBAT_BAG_SWAPS))
    -- Clean test bag or test regen equips 60021 cleanly once out of combat!
    _G._IN_COMBAT = false
    _G._FireEvent("PLAYER_REGEN_ENABLED")
    _G._TickAll(0.5)
    assert(PopLastIBEquip() == 1050 or #COMBAT_BAG_SWAPS == 1, "PLAYER_REGEN_ENABLED must flush deferred IB/bag equip!")
    if PopLastIBEquip() == 1050 then
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")
    end
    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerItemLink = function() return nil end

    -- And when ibEquipInCombat=false -> combat blocks proactively until regen
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({ { guid = 1051, entry = 60002, forge = 0, flags = 49, link = "item:60002:0:0:0:0:0:0" } })
    AP:SetSetting("ibEquipInCombat", false)
    _G._IN_COMBAT = true
    local okC1, rC1 = AP:RunItemBankAutoEquip(false)
    assert(okC1 == false and rC1 == "combat", "ibEquipInCombat=false must defer combat IB auto-equip")
    _G._IN_COMBAT = false
    _G._FireEvent("PLAYER_REGEN_ENABLED")
    _G._TickAll(0.6)
    assert(PopLastIBEquip() == 1051, "PLAYER_REGEN_ENABLED must flush deferred IB equip!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")
    AP:SetSetting("ibEquipInCombat", true)
    _G.CursorHasItem = function() return false end

    -- 12f: Manual equipment change triggers 15s grace period
    _G._TIME = _G._TIME + 5.0 -- > 2.5s after last auto-swap -> treated as manual user swap
    ResetIBScenario({ { guid = 1060, entry = 60002, forge = 0, flags = 49, link = "item:60002:0:0:0:0:0:0" } })
    _G._FireEvent("PLAYER_EQUIPMENT_CHANGED", 1, true)
    local okGr, rGr = AP:RunItemBankAutoEquip(false)
    assert(okGr == false and rGr == "grace", "Manual equip must trigger 15s grace pause")
    assert(AP:GetItemBankEquipSummary(true).graceRemain >= 14, "graceRemain should report ~15s")
    _G._TickAll(15.5)
    assert(PopLastIBEquip() == 1060, "After 15s grace expires, auto-equip must resume!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")

    -- 12g: ASMSG_WH_IBG fallback before /ibank is opened
    _G._TIME = _G._TIME + 5.0
    _G.PRIME_ItemBank = nil
    AP.serverSync.ib.items = {}
    AP.serverSync.ib.loaded = false
    MOCK_EQUIP = {}
    _G._SENT_ADDON = {}
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WH_IBG", "5555:60050", "WHISPER", "TestHero")
    local okWh, _, cWh = AP:RunItemBankAutoEquip(true)
    assert(okWh == true and cWh.guid == 5555 and PopLastIBEquip() == 5555, "ASMSG_WH_IBG fallback equip failed!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")

    -- 12h: Armor equips even when AAMASK has Броня unchecked (ibUseAAMask=false default), AND respects ibUseAAMask=true + ASMSG_IB_WORN!
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({ { guid = 2001, entry = 60002, forge = 0, flags = 49, link = "item:60002:0:0:0:0:0:0" } }) -- Chest (Броня, grp=1)
    AP.autoSwap.groupMask = 22 -- Украш.(2) + Оруж.(4) + Дальн.(16), Броня(1) = OFF!
    AP:SetSetting("ibUseAAMask", false)
    local okIndep, _, cIndep = AP:RunItemBankAutoEquip(true)
    assert(okIndep == true and cIndep.guid == 2001, "With ibUseAAMask=false, Armor in IB must still equip when AAMASK lacks Броня!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")

    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({ { guid = 2002, entry = 60002, forge = 0, flags = 49, link = "item:60002:0:0:0:0:0:0" } })
    AP.autoSwap.groupMask = 22 -- Украш.(2) + Оруж.(4) + Дальн.(16), Броня(1) = OFF!
    AP:SetSetting("ibUseAAMask", true)
    local okAAM, rAAM = AP:RunItemBankAutoEquip(true)
    assert(okAAM == false and rAAM:find("фильтр", 1, true), "With ibUseAAMask=true and Броня OFF, should skip and report filter, got: " .. tostring(rAAM))
    AP:SetSetting("ibUseAAMask", false)

    -- Test ASMSG_IB_WORN protects tier-2 forged chest even if AP.forgeEquip is empty (e.g. fresh /reload)
    AP.forgeEquip = {}
    MOCK_EQUIP[5] = "item:60001:0:0:0:0:0:0"
    MOCK_ITEMS[60001].done = false
    local _origStatus = _G.CustomAttuneItemStatus
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        if eid == 60001 and (forge or 0) == 0 then return true, false, 100, true end -- absorbed at tier 0
        if eid == 60001 and forge == 2 then return false, false, 45, true end       -- NOT absorbed at tier 2!
        return _origStatus(eid, forge, sfx)
    end
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_WORN", "4:2", "WHISPER", "TestHero") -- 0-based slot 4 == ChestSlot (5), tier 2!
    local okWorn, rWorn = AP:RunItemBankAutoEquip(true)
    assert(okWorn == false and rWorn:find("слоты заняты", 1, true), "ASMSG_IB_WORN tier 2 should protect Chest from premature swap, got: " .. tostring(rWorn))
    _G.CustomAttuneItemStatus = _origStatus

    AP:SetItemBankAutoEquip(false)

    -- Test 13: Auto-Put to ItemBank (ACMSG_IB_PUT, keeps vendor/forge-upgrade items & equipment sets!)
    assert(AP:GetSetting("ibAutoPut") == false, "ibAutoPut must default to false")
    assert(AP:GetSetting("ibAutoPutMode") == "unabsorbed", "ibAutoPutMode must default to unabsorbed")

    local MOCK_BAGS = {}
    local MOCK_SET_BAGSLOTS = {}
    _G.GetContainerNumSlots = function(bag) return (bag >= 0 and bag <= 4) and 16 or 0 end
    _G.GetContainerItemLink = function(bag, slot) return MOCK_BAGS[bag] and MOCK_BAGS[bag][slot] end
    _G.GetContainerItemInfo = function() return nil, 1, false end
    _G.GetNumEquipmentSets = function() return 1 end
    _G.GetEquipmentSetInfo = function() return "PvE" end
    _G.GetEquipmentSetLocations = function() return { [1] = 101 } end
    _G.EquipmentManager_UnpackLocation = function(loc)
        local pair = MOCK_SET_BAGSLOTS[loc]
        if pair then return false, false, true, pair[2], pair[1] end
        return false, false, false, 0, 0
    end

    local function PopLastIBPut()
        for i = #_G._SENT_ADDON, 1, -1 do
            if _G._SENT_ADDON[i].prefix == "ACMSG_IB_PUT" then
                return _G._SENT_ADDON[i].body
            end
        end
        return nil
    end

    -- Reset items + add bag-only mocks
    MOCK_ITEMS[60060] = { name="Чужая ткань", q=4, ilvl=251, loc="INVTYPE_CHEST", done=false, boe=false, cant=true }
    MOCK_ITEMS[60061] = { name="Погл. тир 0 (под ковку)", q=4, ilvl=245, loc="INVTYPE_WAIST", doneMaxForge=0, boe=false }
    MOCK_ITEMS[60062] = { name="Титан погл. (под вендор/алл)", q=4, ilvl=277, loc="INVTYPE_LEGS", done=true, boe=false }
    MOCK_ITEMS[60063] = { name="Сет экип.", q=4, ilvl=264, loc="INVTYPE_SHOULDER", done=false, boe=false }

    -- 13a: mode = "unabsorbed" keeps absorbed (vendor/forge upgrade), cant (vendor/other class), and EquipmentSet; puts bag=0 slot=3 -> "255:25" and bag=2 slot=5 -> "20:4"
    _G._TIME = _G._TIME + 5.0
    _G.PRIME_ItemBank = { items = {}, cap = 200 }
    AP.forgeBag = { [0] = { [4] = 3 }, [2] = {} } -- slot 4 of bag 0 is forged tier 3!
    MOCK_SET_BAGSLOTS = { [101] = { 1, 2 } } -- bag 1, slot 2 is in EquipmentSet!
    MOCK_BAGS = {
        [0] = {
            [1] = "item:60061:0:0:0:0:0:0", -- absorbed tier 0 (needs forge upgrade -> STAY in bag!)
            [2] = "item:60060:0:0:0:0:0:0", -- cant (STAY in bag under unabsorbed!)
            [3] = "item:60002:0:0:0:0:0:0", -- unabsorbed Chest (SHOULD PUT -> 255:25!)
            [4] = "item:60062:0:0:0:0:0:0", -- absorbed tier 3 (STAY in bag under unabsorbed!)
        },
        [1] = {
            [2] = "item:60063:0:0:0:0:0:0", -- in EquipmentSet (MUST STAY!)
        },
        [2] = {
            [5] = "item:60021:0:0:0:0:0:0", -- unabsorbed Head (SHOULD PUT -> 20:4!)
        },
    }
    _G._SENT_ADDON = {}
    local okP1, _, cP1 = AP:RunItemBankAutoPut(true)
    assert(okP1 == true and PopLastIBPut() == "255:25", "Bag 0 slot 3 should translate to 255:25, got: " .. tostring(PopLastIBPut()))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tput", "WHISPER", "TestHero")
    MOCK_BAGS[0][3] = nil
    _G._TIME = _G._TIME + 1.0
    local okP2, _, cP2 = AP:RunItemBankAutoPut(true)
    assert(okP2 == true and PopLastIBPut() == "20:4", "Bag 2 slot 5 should translate to 20:4, got: " .. tostring(PopLastIBPut()))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tput", "WHISPER", "TestHero")
    MOCK_BAGS[2][5] = nil

    -- Now in mode "unabsorbed", remaining items (absorbed tier 0/3, cant, set) MUST STAY in bags!
    _G._TIME = _G._TIME + 1.0
    local okP3, rP3 = AP:RunItemBankAutoPut(true)
    assert(okP3 == false and rP3:find("ковку", 1, true), "Absorbed/cant/set items must stay in bags in unabsorbed mode, got: " .. tostring(rP3))

    -- 13b: Cycle to "unabsorbed_other" -> moves cant (60060 at 255:24), still keeps absorbed upgrade & set!
    local m2 = AP:CycleItemBankPutMode()
    assert(m2 == "unabsorbed_other", "Cycle mode 2 failed")
    local okP4 = AP:RunItemBankAutoPut(true)
    assert(okP4 == true and PopLastIBPut() == "255:24", "unabsorbed_other should put cant chest (255:24), got: " .. tostring(PopLastIBPut()))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tput", "WHISPER", "TestHero")
    MOCK_BAGS[0][2] = nil

    -- 13c: Cycle to "all_except_upgrade" -> keeps absorbed tier 3 non-set gear (60062) + tier 0 upgrade (60061) + set (60063) in bags,
    -- while depositing absorbed non-disenchantable Mor'Kel set item (47748)!
    local m3 = AP:CycleItemBankPutMode()
    assert(m3 == "all_except_upgrade", "Cycle mode 3 failed")
    _G._TIME = _G._TIME + 1.0
    local okP5, rP5 = AP:RunItemBankAutoPut(true)
    assert(okP5 == false and rP5:find("ковку", 1, true), "all_except_upgrade must keep absorbed non-set gear 60062 in bags! got: " .. tostring(okP5) .. " (" .. tostring(rP5) .. ")")
    MOCK_ITEMS[47748] = { name="Капюшон завоеваний Кадгара", q=4, ilvl=232, loc="INVTYPE_HEAD", done=true, boe=false }
    MOCK_BAGS[0][4] = "item:47748:0:0:0:0:0:0"
    _G._TIME = _G._TIME + 1.0
    okP5 = AP:RunItemBankAutoPut(true)
    assert(okP5 == true and PopLastIBPut() == "255:26", "all_except_upgrade must deposit absorbed non-DE set item 47748 (255:26), got: " .. tostring(PopLastIBPut()))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tput", "WHISPER", "TestHero")
    MOCK_BAGS[0][4] = nil

    _G._TIME = _G._TIME + 1.0
    local okP6, rP6 = AP:RunItemBankAutoPut(true)
    assert(okP6 == false and rP6:find("ковку", 1, true), "Upgrade-eligible tier 0 + EquipmentSet must STILL stay even in all_except_upgrade! got: " .. tostring(rP6))

    -- 13d: Manual ASMSG_IB_RES take pauses auto-put for 45s; MerchantFrame open pauses auto-put; full IB stops auto-put!
    AP:SetSetting("ibAutoPutMode", "unabsorbed")
    MOCK_BAGS[0][3] = "item:60002:0:0:0:0:0:0"
    AP:SetItemBankAutoPut(true)
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\ttake", "WHISPER", "TestHero")
    local okTk, rTk = AP:RunItemBankAutoPut(false)
    assert(okTk == false and rTk == "manual_pause", "Manual take should pause auto-put for 45s, got: " .. tostring(rTk))

    _G._TIME = _G._TIME + 50.0
    _G.PRIME_ItemBank = { items = { { guid=1 }, { guid=2 } }, cap = 2 }
    local okFull, rFull = AP:RunItemBankAutoPut(false)
    assert(okFull == false and rFull:find("заполнен", 1, true), "Full IB must stop auto-put, got: " .. tostring(rFull))

    AP:SetItemBankAutoPut(false)

    -- Test 14: Regression checks for audit fixes (ASMSG_IB_ADD + WH_IBG merge, recentEquipTier guard, SetBagItem Soulbound BoE override, RedLine vs Rep exemption, bag Finger1 direct equip)
    _G._TIME = _G._TIME + 10.0
    _G.PRIME_ItemBank = nil
    AP.serverSync.ib.items = {}
    AP.serverSync.ib.byGuid = {}
    AP.serverSync.ib.loaded = false
    AP.serverSync.ib.fullLoaded = false
    AP.serverSync.wh.ibg = {}
    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerItemLink = function() return nil end
    MOCK_EQUIP = {}

    -- 14a: ASMSG_WH_IBG (2 items) + incremental ASMSG_IB_ADD (1 item) MUST merge into 3 items (never wipe WH_IBG!)
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WH_IBG", "8101:60050;8102:60021", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ADD", "8103:60002:0:0:0:0:0:0:0:49:10:0", "WHISPER", "TestHero")
    assert(AP:GetItemBankEquipSummary(false).itemCount == 3, "ASMSG_IB_ADD must merge with WH_IBG before fullLoaded, got " .. tostring(AP:GetItemBankEquipSummary(false).itemCount))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RESET", "1\t200\t0\t0\t0\t0\t0\t1", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ITEM", "8103:60002:0:0:0:0:0:0:0:49:10:0", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DONE", "", "WHISPER", "TestHero")
    assert(AP:GetItemBankEquipSummary(false).itemCount == 1, "After full ASMSG_IB_RESET + DONE, fullLoaded should switch to exact dump (1)")

    -- 14b: Equipping tier-2 copy of same entry (60001) protects ChestSlot for 2.5s before ASMSG_FORGE_MAP arrives
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({
        { guid = 8201, entry = 60001, forge = 2, flags = 49, link = "item:60001:0:0:0:0:0:0" },
        { guid = 8202, entry = 60002, forge = 0, flags = 49, link = "item:60002:0:0:0:0:0:0" },
    })
    AP.forgeEquip = {}
    MOCK_EQUIP[5] = nil
    local _origSt2 = _G.CustomAttuneItemStatus
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        if eid == 60001 and (forge or 0) < 2 then return true, false, 100, true end
        if eid == 60001 and forge == 2 then return false, false, 10, true end
        return _origSt2(eid, forge, sfx)
    end
    AP.autoSwap.orderWorst = false -- ilvl 264 (60002) first? Set orderWorst=true so 60001 (ilvl 232) equips first!
    AP.autoSwap.orderWorst = true
    local okT2, _, cT2 = AP:RunItemBankAutoEquip(true)
    assert(okT2 == true and cT2.guid == 8201, "Should equip tier-2 60001")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")
    MOCK_EQUIP[5] = "item:60001:0:0:0:0:0:0"
    AP.forgeEquip = {} -- Simulate delay before ASMSG_FORGE_MAP!
    _G._TIME = _G._TIME + 0.5
    local okT2b, rT2b = AP:RunItemBankAutoEquip(true)
    assert(okT2b == false and rT2b:find("слоты заняты", 1, true), "recentEquipTier guard must protect newly equipped tier-2 60001 from being replaced before ASMSG_FORGE_MAP! got: " .. tostring(rT2b))
    _G.CustomAttuneItemStatus = _origSt2

    -- 14c: SetBagItem soulbound override on BoE template + CanPlayerEquipTip red-line check + direct bag Finger1 equip!
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({})
    MOCK_EQUIP[11] = "item:60040:0:0:0:0:0:0" -- Finger0 unabsorbed
    MOCK_EQUIP[12] = "item:60042:0:0:0:0:0:0" -- Finger1 absorbed (done=true)
    MOCK_ITEMS[60045] = { name="Кольчужные сапоги (чуж.)", q=4, ilvl=245, loc="INVTYPE_FEET", done=false, boe=false, red=true }
    MOCK_ITEMS[60046] = { name="Боевой BoE привязан", q=4, ilvl=251, loc="INVTYPE_FINGER", done=false, boe=true, soulboundInBag=true }
    local _bag14 = { [0] = { [1] = "item:60045:0:0:0:0:0:0", [2] = "item:60046:0:0:0:0:0:0" } }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
    _G.GetContainerItemLink = function(b, s) return _bag14[b] and _bag14[b][s] end
    _G.GetContainerItemInfo = function() return nil, 1, false end
    _G.AP_IBAutoScanTipTextLeft2 = AP_IBAutoScanTipTextLeft2 or { _t = "", GetText = function(self) return self._t end }
    AP_IBAutoScanTipTextLeft2.GetTextColor = function(self) if self._red then return 1.0, 0.1, 0.1 else return 1.0, 1.0, 1.0 end end
    function AP_IBAutoScanTip:SetBagItem(b, s)
        local lk = _bag14[b] and _bag14[b][s]
        local id = lk and tonumber(tostring(lk):match("(%d+)"))
        local m = id and MOCK_ITEMS[id]
        AP_IBAutoScanTipTextLeft2._red = (m and m.red) or false
        if m and m.soulboundInBag then
            AP_IBAutoScanTipTextLeft2._t = "Персональный предмет"
        elseif m and m.red then
            AP_IBAutoScanTipTextLeft2._t = "Требуется: Кольчуга"
        else
            AP_IBAutoScanTipTextLeft2._t = "Персональный предмет"
        end
        self._lines = 2
    end
    local _swaps14 = {}
    local _pick14 = nil
    _G.ClearCursor = function() _pick14 = nil end
    _G.PickupContainerItem = function(b, s) _pick14 = { b=b, s=s, lk=_bag14[b][s] } end
    _G.CursorHasItem = function() return _pick14 ~= nil end
    _G.EquipCursorItem = function(id) table.insert(_swaps14, id); _pick14 = nil end

    AP.autoSwap.boeAllowed = false -- BoE off, BUT 60046 is already soulbound in bag -> allowed directly into Finger1 (slot 12), while red-line 60045 is blocked!
    AP:SetSetting("ibAutoEquip", true)
    local ok14, r14, c14 = AP:RunItemBankAutoEquip(true)
    assert(ok14 == true and r14 == "equipped_bag" and c14.entry == 60046 and _swaps14[1] == 12,
        "Bag Finger1 should skip red-line 60045 and equip soulbound BoE 60046 into slot 12 directly! got: " .. tostring(r14))
    AP:SetItemBankAutoEquip(false)
    _G.CursorHasItem = function() return false end
    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerItemLink = function() return nil end

    -- Test 15: GetOwnedUpgradeCandidates merge, Titan's Grip OH, ASMSG_IB_RES rollback, skill cache reset, and Safe IB Splitter
    -- 15a: ASMSG_IB_ADD before full /ibank still keeps ASMSG_WH_IBG items in GetOwnedUpgradeCandidates
    ResetIBScenario({})
    AP.Data = AP.Data or { TopMap = {} }
    local _origGetInfo = AP.GetItemInfo
    AP.GetItemInfo = function(self, eid)
        local m = MOCK_ITEMS[eid]
        if not m then return nil end
        return {
            itemId = eid, name = m.name, quality = m.q, ilvl = m.ilvl,
            doneTier = m.done and 3 or -1, isCompleted = m.done == true,
            curPct = m.done and 100 or 0, coreStatsSum = 1000, primaryZone = 1,
        }
    end
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WH_IBG", "9501:60001;9502:60002", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ADD", "9501:60001:0:0:0:0:0:0:0:49:100:50:1", "WHISPER", "TestHero")
    local owned15 = AP:GetOwnedUpgradeCandidates()
    local seen60001, seen60002 = false, false
    for _, row in ipairs(owned15) do
        if row.itemId == 60001 and row.where == "itembank" then seen60001 = true end
        if row.itemId == 60002 and row.where == "itembank" then seen60002 = true end
    end
    assert(seen60001 and seen60002, "GetOwnedUpgradeCandidates must merge SS.ib.items + SS.wh.ibg before fullLoaded!")
    AP.GetItemInfo = _origGetInfo

    -- 15b: Warrior Titan's Grip (46917) unlocks SecondaryHandSlot when MH holds 2H, equips 2H sword in bag to slot 17, skips 2H staff
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({})
    local _origKnown = _G.IsSpellKnown
    _G.IsSpellKnown = function(sp) return sp == 46917 or sp == 674 end
    MOCK_EQUIP[16] = "item:60030:0:0:0:0:0:0" -- MH 2H NOT absorbed (busy), so only SecondaryHandSlot (17) is replaceable!
    MOCK_ITEMS[60030].done = false
    MOCK_ITEMS[60032] = { name="Посох неподх.", q=4, ilvl=264, loc="INVTYPE_2HWEAPON", subType="Посохи", done=false }
    MOCK_ITEMS[60033] = { name="Титанический двуручник ОХ", q=4, ilvl=251, loc="INVTYPE_2HWEAPON", subType="Двуручные мечи", done=false }
    local _bag15b = { [0] = { [1] = "item:60032:0:0:0:0:0:0", [2] = "item:60033:0:0:0:0:0:0" } }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
    _G.GetContainerItemLink = function(b, s) return _bag15b[b] and _bag15b[b][s] end
    function AP_IBAutoScanTip:SetBagItem(b, s)
        AP_IBAutoScanTipTextLeft2._red = false
        AP_IBAutoScanTipTextLeft2._t = "Персональный предмет"
        self._lines = 2
    end
    local _swaps15b = {}
    local _pick15b = nil
    _G.ClearCursor = function() _pick15b = nil end
    _G.PickupContainerItem = function(b, s) _pick15b = { b=b, s=s } end
    _G.CursorHasItem = function() return _pick15b ~= nil end
    _G.EquipCursorItem = function(id) table.insert(_swaps15b, id); _pick15b = nil end

    AP:SetSetting("ibAutoEquip", true)
    local ok15b, r15b, c15b = AP:RunItemBankAutoEquip(true)
    assert(ok15b == true and r15b == "equipped_bag" and c15b.entry == 60033 and _swaps15b[1] == 17,
        "Titan's Grip should skip 2H staff 60032 and equip 2H sword 60033 directly to slot 17! got: " .. tostring(r15b))
    AP:SetItemBankAutoEquip(false)
    MOCK_ITEMS[60030].done = false
    _G.IsSpellKnown = _origKnown
    _G.CursorHasItem = function() return false end
    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerItemLink = function() return nil end

    -- 15c: ASMSG_IB_RES failure rolls back recentEquipTier/forgeEquip AND PLAYER_LEVEL_UP clears canEquipCache
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({
        { guid = 9601, entry = 60001, forge = 2, flags = 49, link = "item:60001:0:0:0:0:0:0" },
    })
    MOCK_ITEMS[60001].done = false
    AP:SetSetting("ibAutoEquip", true)
    local ok15c = AP:RunItemBankAutoEquip(true)
    assert(ok15c == true and AP.forgeEquip[5] == 2, "Pending equip should set forgeEquip[5]=2")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "4\tОшибка боя", "WHISPER", "TestHero")
    assert(AP.forgeEquip[5] == nil, "Failed ASMSG_IB_RES must restore AP.forgeEquip[5] to previous value!")
    AP:SetItemBankAutoEquip(false)

    -- Test dynamic skill cache invalidation via PLAYER_LEVEL_UP
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({})
    MOCK_ITEMS[60047] = { name="Кольчужные наручи (позже изучено)", q=4, ilvl=245, loc="INVTYPE_WRIST", done=false, red=true }
    local _bag15c = { [0] = { [1] = "item:60047:0:0:0:0:0:0" } }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
    _G.GetContainerItemLink = function(b, s) return _bag15c[b] and _bag15c[b][s] end
    function AP_IBAutoScanTip:SetBagItem(b, s)
        local lk = _bag15c[b] and _bag15c[b][s]
        local id = lk and tonumber(tostring(lk):match("(%d+)"))
        local m = id and MOCK_ITEMS[id]
        AP_IBAutoScanTipTextLeft2._red = (m and m.red) or false
        AP_IBAutoScanTipTextLeft2._t = "Персональный предмет"
        self._lines = 2
    end
    local _swaps15c = {}
    local _pick15c = nil
    _G.ClearCursor = function() _pick15c = nil end
    _G.PickupContainerItem = function(b, s) _pick15c = { b=b, s=s } end
    _G.CursorHasItem = function() return _pick15c ~= nil end
    _G.EquipCursorItem = function(id) table.insert(_swaps15c, id); _pick15c = nil end
    AP:SetSetting("ibAutoEquip", true)
    local ok15cPre = AP:RunItemBankAutoEquip(true)
    assert(ok15cPre == false, "Red-line 60047 should initially be skipped and cached")
    -- Now player learns skill and gains a level!
    MOCK_ITEMS[60047].red = false
    _G._FireEvent("PLAYER_LEVEL_UP", 80)
    _G._TIME = _G._TIME + 1.0
    local ok15cPost, r15cPost, c15cPost = AP:RunItemBankAutoEquip(true)
    assert(ok15cPost == true and r15cPost == "equipped_bag" and c15cPost.entry == 60047,
        "PLAYER_LEVEL_UP must clear canEquipCache so 60047 becomes equippable! got: " .. tostring(r15cPost))
    AP:SetItemBankAutoEquip(false)
    _G.CursorHasItem = function() return false end
    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerItemLink = function() return nil end

    -- 15d: Safe ItemBank Duplicate Splitter (protects unabsorbed, blacklist, mixed forge buckets, and 1 copy < forge 3; batches uniform stacks via SPLITN!)
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({})
    MOCK_ITEMS[61001] = { name="Непогл. вещь", q=4, ilvl=251, loc="INVTYPE_CHEST", done=false, doneMaxForge=-1 }
    MOCK_ITEMS[61002] = { name="В ЧС вещь", q=4, ilvl=251, loc="INVTYPE_HEAD", done=true }
    MOCK_ITEMS[61003] = { name="Смешанный тир", q=4, ilvl=251, loc="INVTYPE_LEGS", doneMaxForge=0 }
    MOCK_ITEMS[61004] = { name="Ковка дублей", q=4, ilvl=251, loc="INVTYPE_WAIST", doneMaxForge=1 }
    MOCK_ITEMS[61005] = { name="Полностью погл. стек", q=4, ilvl=264, loc="INVTYPE_FEET", done=true }
    AP.blacklist = AP.blacklist or {}
    AP.blacklist["61002:-1"] = true

    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RESET", "9\t200\t0\t1\t450\t1\t0\t5\t1", "WHISPER", "TestHero")
    local splitBody15 = table.concat({
        "9001:61001:0:0:0:0:0:0:0:49:100:50:1", -- unabsorbed -> NEVER split
        "9002:61002:0:0:0:0:0:3:0:49:100:50:1", -- blacklisted -> NEVER split
        "9101:61003:0:0:0:0:0:0:0:49:100:50:1", -- absorbed forge 0 (mixed bucket with 9102!) -> single SPLIT 9101 only!
        "9102:61003:0:0:0:0:0:2:0:49:100:50:1", -- unabsorbed forge 2 -> NEVER split, blocks SPLITN for 61003!
        "9201:61004:0:0:0:0:0:0:0:49:100:50:1", -- forge 0 duplicate -> split single 9201
        "9202:61004:0:0:0:0:0:1:0:49:100:50:1", -- highest forge < 3 -> KEPT for forge upgrade!
        "9301:61005:12:0:0:0:0:3:0:49:100:50:1", -- uniform completed stack x3 sfx=12 -> batch SPLITN 61005:3:12!
        "9302:61005:12:0:0:0:0:3:0:49:100:50:1",
        "9303:61005:12:0:0:0:0:3:0:49:100:50:1",
    }, ";")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ITEM", splitBody15, "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DONE", "", "WHISPER", "TestHero")

    local plan15d = AP:GetItemBankSplitPlan(true)
    assert(plan15d.available == true and plan15d.dspBatch == true and plan15d.sfxBatch == true, "IB split plan metadata invalid")
    assert(plan15d.keptForge == 2, "Must keep 1 copy each for <t3 61003 (only 1 done? wait 9101) & 61004! got: " .. tostring(plan15d.keptForge))
    -- Wait: let's check what 61003 did: 9101 has forge=0, doneMaxForge=0 -> done, not done at 3 -> ALSO kept 1 copy!
    -- Good! Both 61003 (1 copy at forge 0) AND 61004 (highest copy 9202 at forge 1) get kept for <t3 forge upgrades, leaving 9201 (61004) + 3x 61005 = 4 split items!
    assert(plan15d.totalCount == 4 and plan15d.groupCount == 2,
        "Expected 4 split items across 2 groups (61005 x3 batch + 61004 duplicate 9201); got total=" .. tostring(plan15d.totalCount) .. " grp=" .. tostring(plan15d.groupCount))

    _G._SENT_ADDON = {}
    local okSp1, kindSp1 = AP:StartItemBankSplit(true)
    assert(okSp1 == true and kindSp1 == "splitn", "First split step must send batch ACMSG_IB_SPLITN! got: " .. tostring(kindSp1))
    assert(_G._SENT_ADDON[1].prefix == "ACMSG_IB_SPLITN" and _G._SENT_ADDON[1].body == "61005:3:12",
        "Unexpected SPLITN payload: " .. tostring(_G._SENT_ADDON[1].prefix) .. "=" .. tostring(_G._SENT_ADDON[1].body))

    -- Simulate server removing 61005 stack & acknowledging split -> next step splits 9201 via single ACMSG_IB_SPLIT!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DEL", "9301", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DEL", "9302", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DEL", "9303", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_DSP_MASS", "3\t3\t\t413050:3\t0\t100", "WHISPER", "TestHero")
    assert(AP.serverSync.ibSplit.doneCount == 3)
    _G._TickAll(0.45)
    assert(_G._SENT_ADDON[#_G._SENT_ADDON].prefix == "ACMSG_IB_SPLIT" and _G._SENT_ADDON[#_G._SENT_ADDON].body == "9201",
        "Second split step must send single ACMSG_IB_SPLIT 9201 preserving 9202! got: " .. tostring(_G._SENT_ADDON[#_G._SENT_ADDON].prefix) .. "=" .. tostring(_G._SENT_ADDON[#_G._SENT_ADDON].body))
    AP:StopItemBankSplit()
    AP.blacklist["61002:-1"] = nil

    -- Test 16: ClassifyBagItem respects tier-3 completion under ibAutoPut all_except_upgrade + ACTIVE_TALENT_GROUP_CHANGED triggers InvalidateCaches(false)
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({})
    local _invCalls16 = 0
    local _origInv16 = AP.InvalidateCaches
    AP.InvalidateCaches = function(self, zoneOnly) if zoneOnly == false then _invCalls16 = _invCalls16 + 1 end end
    _G._FireEvent("ACTIVE_TALENT_GROUP_CHANGED")
    assert(_invCalls16 == 1, "ACTIVE_TALENT_GROUP_CHANGED must call AP:InvalidateCaches(false)")
    AP.InvalidateCaches = _origInv16

    AP:SetSetting("ibAutoPutMode", "all_except_upgrade")
    AP.forgeBag = { [0] = {}, [1] = {} }
    MOCK_ITEMS[61010] = { name="Базовый 0/3 (погл. только т0)", q=4, ilvl=245, loc="INVTYPE_WAIST", doneMaxForge=0 }
    MOCK_ITEMS[61011] = { name="Базовый 0 (но тир 3 уже закрыт)", q=4, ilvl=251, loc="INVTYPE_LEGS", done=true }
    MOCK_ITEMS[47748] = { name="Капюшон завоеваний Кадгара", q=4, ilvl=232, loc="INVTYPE_HEAD", done=true }
    local _bag16 = { [0] = { [1] = "item:61010:0:0:0:0:0:0", [2] = "item:61011:0:0:0:0:0:0", [3] = "item:47748:0:0:0:0:0:0" } }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
    _G.GetContainerItemLink = function(b, s) return _bag16[b] and _bag16[b][s] end
    _G.GetContainerItemInfo = function() return nil, 1, false end
    _G._SENT_ADDON = {}
    local ok16, r16, c16 = AP:RunItemBankAutoPut(true)
    assert(ok16 == true and c16 and c16.eid == 47748,
        "all_except_upgrade must keep absorbed forge/DE gear 61010/61011 in bags and deposit non-DE set item 47748! got: " .. tostring(c16 and c16.eid) .. " (" .. tostring(r16) .. ")")
    AP:SetSetting("ibAutoPutMode", "unabsorbed")
    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerItemLink = function() return nil end

    -- Test 17: Renamed Talorian summon (91200) + Secure macro target + RaidMark + PrimeAH [BL] badge
    local _origComp = _G.GetCompanionInfo
    local _calledComp = nil
    _G.CallCompanion = function(kind, idx) _calledComp = { kind = kind, idx = idx } end
    _G.GetCompanionInfo = function(kind, idx)
        if kind == "CRITTER" and idx == 1 then
            return 500031, "МойСпутник", 91200, "Interface\\Icons\\Spell_Arcane_TeleportMoonglade", 0
        end
        return nil
    end
    _G._TIME = _G._TIME + 5.0
    local sumOk = TalorianTP_SummonIfNeeded()
    assert(sumOk == true and _calledComp and _calledComp.idx == 1, "Renamed Talorian (spell 91200) must summon via CallCompanion!")
    local secBtn = TalorianTP_EnsureSecureExecButton()
    local macTxt = secBtn and secBtn.GetAttribute and secBtn:GetAttribute("macrotext") or ""
    assert(macTxt:find("/targetexact [nocombat] МойСпутник", 1, true), "SecureExecBtn macro must target renamed Talorian with [nocombat]! got: " .. tostring(macTxt))

    -- 17b: Target named "МойСпутник" gets recognized & marked (raid icon 3), including genitive declension, npc token & freshly-summoned grace
    do
        local _marks17 = {}
        local _origUnitName = _G.UnitName
        local _origUnitExists = _G.UnitExists
        local _origTipSetUnit = TalorianUnitScanTooltip and TalorianUnitScanTooltip.SetUnit
        local _origTipNumLines = TalorianUnitScanTooltip and TalorianUnitScanTooltip.NumLines
        _G.UnitExists = function(u)
            if u == "npc" or u == "target" then return true end
            return _origUnitExists(u)
        end
        _G.UnitName = function(u)
            if u == "player" then return "Саша" end
            if u == "target" or u == "npc" then return "МойСпутник" end
            return _origUnitName(u)
        end
        _G.UnitIsVisible = function() return nil end
        _G.GetRaidTargetIndex = function() return nil end
        _G.SetRaidTarget = function(u, idx) _marks17[u] = idx end
        _G.GetCompanionInfo = function(kind, idx)
            if kind == "CRITTER" and idx == 1 then
                return 500031, "МойСпутник", 91200, "Interface\\Icons\\Spell_Arcane_TeleportMoonglade", 0
            end
            return nil
        end
        if TalorianUnitScanTooltip then
            TalorianUnitScanTooltip.SetUnit = function(self)
                self.lines = { "МойСпутник", "Спутник Саши" }
                return true
            end
            TalorianUnitScanTooltip.NumLines = function() return 2 end
        end
        -- Freshly summoned grace (lastSummonTime recent -> isCurrent=0 allowed) + nil UnitIsVisible + Russian genitive + "npc" token!
        _G._TIME = _G._TIME + 0.5
        TalorianTP_SummonIfNeeded()
        TalorianTP_CheckAndMark(false)
        assert(_marks17.target == 3 and _marks17.npc == 3,
            "Talorian target & npc must be marked with diamond (3)! t=" .. tostring(_marks17.target) .. " n=" .. tostring(_marks17.npc))
        local _origGGO = _G.GetGossipOptions
        _G.GetGossipOptions = function() return end
        _marks17 = {}
        _G._FireEvent("GOSSIP_SHOW")
        _G.GetGossipOptions = _origGGO
        assert(_marks17.npc == 3, "GOSSIP_SHOW must mark npc Talorian with diamond (3)!")
        -- Verify SecureExecBtn macro starts with /cleartarget when not yet summoned
        local secBtn2 = TalorianTP_EnsureSecureExecButton()
        local mac2 = secBtn2 and secBtn2.GetAttribute and secBtn2:GetAttribute("macrotext") or ""
        assert(mac2:find("/cleartarget [nocombat]", 1, true) and mac2:find("/targetexact [nocombat] МойСпутник", 1, true),
            "Unsummoned SecureExecBtn macro must /cleartarget [nocombat] + target custom name! got=" .. tostring(mac2))
        if TalorianUnitScanTooltip then
            TalorianUnitScanTooltip.SetUnit = _origTipSetUnit
            TalorianUnitScanTooltip.NumLines = _origTipNumLines
        end
        _G.UnitIsVisible = function() return true end
        _G.UnitExists = _origUnitExists
        _G.UnitName = _origUnitName
        _G.GetCompanionInfo = _origComp
    end

    -- 17c: PrimeAH row badge shows [ЧС] on blacklisted item
    MOCK_ITEMS[61015] = { name="В ЧС на ауке", q=4, ilvl=251, loc="INVTYPE_CHEST", done=false }
    AP.blacklist = AP.blacklist or {}
    AP.blacklist["61015:-1"] = true
    local _ahRow = CreateFrame("Frame", "AP_TestAHRow")
    _ahRow:Show()
    _ahRow.data = { entry = 61015, randProp = 0 }
    local _ahFrame = CreateFrame("Frame", "PrimeAuctionHouseFrame")
    _ahFrame:Show()
    _G.PrimeAH = { frame = _ahFrame, panels = { browse = { IsShown = function() return true end } }, browse = { list = { rows = { _ahRow }, data = { { entry = 61015, minBuy = 1000, qty = 1 } } } } }
    AP:RefreshAuctionHelper()
    assert(_ahRow._apTag and _ahRow._apTag:GetText():find("ЧС", 1, true), "PrimeAH badge must warn [ЧС] on blacklisted item!")
    _ahFrame:Hide()
    _G.PrimeAH = nil
    AP.blacklist["61015:-1"] = nil

    -- Test 18: Valdris Auto-Upgrader (ASMSG_IPROG_OPEN / HELLO / INFO / RESULT, Mor'Kel skip 21, tier resource isolation 13, 3s throttle pipelining, target tier cap)
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({})
    MOCK_ITEMS[62001] = { name="Кольцо 0/3 (погл.)", q=4, ilvl=245, loc="INVTYPE_FINGER", doneMaxForge=0 }
    MOCK_ITEMS[62002] = { name="Перчатки Мор'Кела 0/3", q=4, ilvl=251, loc="INVTYPE_HAND", doneMaxForge=0 }
    MOCK_ITEMS[62003] = { name="Наплечники 2/3 (нет астр. пыли)", q=4, ilvl=264, loc="INVTYPE_SHOULDER", doneMaxForge=2 }
    MOCK_ITEMS[62004] = { name="Плащ непоглощ. 0/3", q=4, ilvl=251, loc="INVTYPE_CLOAK", done=false, doneMaxForge=-1 }
    local _bag18 = {
        [0] = {
            [1] = "item:62001:0:0:0:0:0:0", -- forge 0, absorbed -> valid 0->1
            [2] = "item:62002:0:0:0:0:0:0", -- forge 0, absorbed -> Mor'Kel status 21 -> skip
            [3] = "item:62003:0:0:0:0:0:0", -- forge 2, absorbed -> lack dust status 13 -> block tier 3, MUST still upgrade 62001!
            [4] = "item:62004:0:0:0:0:0:0", -- unabsorbed -> filtered out locally!
        },
    }
    AP.forgeBag = { [0] = { [1] = 0, [2] = 0, [3] = 2, [4] = 0 } }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
    _G.GetContainerItemLink = function(b, s) return _bag18[b] and _bag18[b][s] end
    _G.GetContainerItemInfo = function() return nil, 1, false end

    -- Before ItemProgressFrame opens, StartValdrisAutoUpgrade must refuse
    local okClosed, rClosed = AP:StartValdrisAutoUpgrade()
    assert(okClosed == false and rClosed:find("улучш", 1, true), "Must not upgrade when Progression window is closed! got: " .. tostring(rClosed))

    local _ipf = CreateFrame("Frame", "ItemProgressFrame")
    _ipf:Show()
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_HELLO", "2:3:3000:120:1:1:1", "WHISPER", "TestHero")
    local _ipf4 = _G.ItemProgressFrame or CreateFrame("Frame", "ItemProgressFrame")
    _ipf4:Show()
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_OPEN", "1", "WHISPER", "TestHero")
    assert(_G.AP_ValdrisAutoBar and _G.AP_ValdrisAutoBar:IsShown(), "Valdris auto toolbar must attach and show on ItemProgressFrame!")

    -- Scan candidates locally (62004 filtered locally -> 3 items left)
    local cands18, tot18 = AP:GetValdrisCandidates()
    assert(tot18 == 3 and cands18[1].entry == 62002 and cands18[2].entry == 62001 and cands18[3].entry == 62003,
        "Candidates must exclude unabsorbed 62004 and sort tier ASC then ilvl DESC! got tot=" .. tostring(tot18))

    -- Step 1: StartValdrisAutoUpgrade queries 62002 (0:2) -> server returns 21 (Mor'Kel) -> skips & queries 62001 (0:1) -> status 0 -> sends DO!
    _G._TIME = _G._TIME + 1.0
    _G._SENT_SRV = {}
    local okSt, rSt = AP:StartValdrisAutoUpgrade()
    assert(okSt == true and rSt == "query", "Start must query top candidate 0:2! got: " .. tostring(rSt))
    assert(_G._SENT_SRV[1].prefix == "ACMSG_IPROG_QUERY" and _G._SENT_SRV[1].body == "0:2",
        "First query should be 0:2, got: " .. tostring(_G._SENT_SRV[1].body))

    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:2:7702:62002:0:0:1:0:21\t\tПерчатки", "WHISPER", "TestHero")
    _G._TickAll(0.45)
    assert(_G._SENT_SRV[#_G._SENT_SRV].prefix == "ACMSG_IPROG_QUERY" and _G._SENT_SRV[#_G._SENT_SRV].body == "0:1",
        "After Mor'Kel 21, must query 0:1 after anti-flood gap! got: " .. tostring(_G._SENT_SRV[#_G._SENT_SRV].body))

    -- Server confirms 0:1 status 0 with guid 7701 -> immediately sends ACMSG_IPROG_DO "0:1:7701"!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:1:7701:62001:0:0:1:10:0\t70017,5,10\tКольцо", "WHISPER", "TestHero")
    _G._TickAll(0.10)
    assert(_G._SENT_SRV[#_G._SENT_SRV].prefix == "ACMSG_IPROG_DO" and _G._SENT_SRV[#_G._SENT_SRV].body == "0:1:7701",
        "Confirmed item must send ACMSG_IPROG_DO 0:1:7701! got: " .. tostring(_G._SENT_SRV[#_G._SENT_SRV].prefix) .. "=" .. tostring(_G._SENT_SRV[#_G._SENT_SRV].body))

    -- Server returns success RESULT (0:0:1:62001:0:1:8801) -> eagerly sets forgeBag[0][1]=1 and queries 0:3 at metronome midpoint during 3.15s DO cooldown!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:1:62001:0:1:8801\tГотово", "WHISPER", "TestHero")
    assert(AP.forgeBag[0][1] == 1 and AP:GetValdrisUpgradeSummary().doneCount == 1, "Success RESULT must bump forgeBag and doneCount!")
    _G._TickAll(0.90)
    assert(_G._SENT_SRV[#_G._SENT_SRV].prefix == "ACMSG_IPROG_QUERY" and _G._SENT_SRV[#_G._SENT_SRV].body == "0:3",
        "During DO throttle cooldown, should already query next candidate 0:3 at midpoint! got: " .. tostring(_G._SENT_SRV[#_G._SENT_SRV].body))

    -- Test tier target limit (maxTier=2) excludes forge>=2 items cleanly (while keeping persistent st=21 item 62002 excluded!)
    AP:StopValdrisAutoUpgrade()
    AP:SetValdrisMaxTier(2)
    AP.forgeBag[0][1] = 2 -- pretend 62001 now forge=2 as well
    local candsMax2Zero, totMax2Zero = AP:GetValdrisCandidates()
    assert(totMax2Zero == 0, "maxTier=2 must exclude forge>=2 and learned st=21 items! got tot=" .. tostring(totMax2Zero))
    MOCK_ITEMS[62001].doneMaxForge = 1
    AP.forgeBag[0][1] = 1 -- forge=1 (absorbed) < maxTier=2 must be eligible while forge=2 (62003) and st=21 (62002) remain excluded
    local candsMax2, totMax2 = AP:GetValdrisCandidates()
    assert(totMax2 == 1 and candsMax2[1].entry == 62001, "maxTier=2 must allow forge<2 and exclude forge>=2! got tot=" .. tostring(totMax2))
    MOCK_ITEMS[62001].doneMaxForge = 0
    AP:SetValdrisMaxTier(3)
    AttuneParserDB.valdrisKnownSkip = nil
    _ipf:Hide()
    _G.ItemProgressFrame = nil
    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerItemLink = function() return nil end

    -- Test 19: Valdris Item Picker with icons, Alt+Click (bag & PaperDoll), specialty bag skip, equipped unequip+select, RESULT relocation, PairedSlotSafe 2H guard
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({})
    MOCK_EQUIP[1] = "item:63001:0:0:0:0:0:0"
    MOCK_ITEMS[63001] = { name="Шлем надетый 0/3", q=4, ilvl=258, loc="INVTYPE_HEAD", doneMaxForge=0 }
    MOCK_ITEMS[63002] = { name="Ботинки в сумке 0/3", q=4, ilvl=245, loc="INVTYPE_FEET", doneMaxForge=0 }
    AP.forgeEquip = { [1] = 0 }
    AP.forgeBag = { [0] = { [1] = 0 }, [1] = {} }
    local _bag19 = {
        [0] = { [1] = "item:63002:0:0:0:0:0:0" }, -- [0][2] empty!
        [1] = {}, -- specialty bag (bagType = 64 e.g. Enchanting bag) must be skipped!
    }
    local _cursorItem = nil
    _G.GetContainerNumSlots = function(b) return (b == 0 or b == 1) and 4 or 0 end
    _G.GetContainerNumFreeSlots = function(b)
        if b == 0 then return 3, 0 end
        if b == 1 then return 4, 64 end
        return 0, 0
    end
    _G.GetContainerItemLink = function(b, s) return _bag19[b] and _bag19[b][s] end
    _G.GetContainerItemInfo = function(b, s) return (_bag19[b] and _bag19[b][s]) and "Interface\\Icons\\INV_Misc_Gear_01" or nil, 1, false end
    _G.CursorHasItem = function() return _cursorItem ~= nil end
    _G.ClearCursor = function() _cursorItem = nil end
    _G.PickupInventoryItem = function(invId)
        local lk = GetInventoryItemLink("player", invId)
        if lk then
            _cursorItem = { from = "inv", invId = invId, link = lk }
            MOCK_EQUIP[invId] = nil
        end
    end
    _G.PickupContainerItem = function(bag, slot)
        if _cursorItem then
            if not _bag19[bag] or not _bag19[bag][slot] then
                _bag19[bag] = _bag19[bag] or {}
                _bag19[bag][slot] = _cursorItem.link
                _cursorItem = nil
                return
            end
        elseif _bag19[bag] and _bag19[bag][slot] then
            _cursorItem = { from = "bag", bag = bag, slot = slot, link = _bag19[bag][slot] }
        end
    end
    _G.IsAltKeyDown = function() return true end
    _G.IsControlKeyDown = function() return false end
    _G.IsShiftKeyDown = function() return false end

    local _dragReceived = nil
    _G.ItemProgressItemSlot = CreateFrame("Button", "ItemProgressItemSlot")
    _G.ItemProgressSlot_OnReceiveDrag = function(self) _dragReceived = _cursorItem and (_cursorItem.bag .. ":" .. _cursorItem.slot) or nil; _G.ClearCursor() end
    _G._bagClickSentinel = function() _G._BAG_CLICK_RAN = true end
    _G.ContainerFrameItemButton_OnClick = _G._bagClickSentinel
    _G.ContainerFrameItemButton_OnModifiedClick = function() _G._RB_CALLED = true end
    _G.PaperDollItemSlotButton_OnModifiedClick = function() end
    _G._RB_CALLED = false

    local _ipf19 = CreateFrame("Frame", "ItemProgressFrame")
    _ipf19:Show()
    local _ipf4 = _G.ItemProgressFrame or CreateFrame("Frame", "ItemProgressFrame")
    _ipf4:Show()
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_OPEN", "1", "WHISPER", "TestHero")

    -- Security/taint check: AttuneParser MUST NOT overwrite _G.ContainerFrameItemButton_OnClick!
    assert(_G.ContainerFrameItemButton_OnClick == _G._bagClickSentinel,
        "AttuneParser MUST NOT overwrite _G.ContainerFrameItemButton_OnClick (taints SpellCanTargetItem/Расщепление)!")

    -- Picker items must include BOTH equipped 63001 and bag 63002 with icons!
    local pickList = AP:GetValdrisPickerItems("all", "")
    local sawEq, sawBag = false, false
    for _, it in ipairs(pickList) do
        if it.isEquipped and it.eid == 63001 and it.tex then sawEq = true end
        if not it.isEquipped and it.eid == 63002 and it.tex then sawBag = true end
    end
    assert(sawEq and sawBag, "Valdris picker list must include both equipped and bag items with icons!")

    -- Toggle Picker UI open & verify rows populated
    AP_ValdrisAutoBar.pickBtn:GetScript("OnClick")(AP_ValdrisAutoBar.pickBtn, "LeftButton")
    assert(_G.AP_ValdrisPickerFrame and _G.AP_ValdrisPickerFrame:IsShown(), "Clicking pickBtn must open AP_ValdrisPickerFrame!")

    -- While SpellIsTargeting() (e.g. Расщепление), Alt+Click must NOT steal click into Valdris!
    local _bagFrame0 = { GetID = function() return 0 end }
    local _bagBtn1 = { GetParent = function() return _bagFrame0 end, GetID = function() return 1 end }
    _G.SpellIsTargeting = function() return true end
    ContainerFrameItemButton_OnModifiedClick(_bagBtn1, "LeftButton")
    assert(_dragReceived == nil, "SpellIsTargeting() active must prevent Valdris Alt+Click hijack!")
    _G.SpellIsTargeting = function() return false end

    -- Normal Alt+Click bag item -> selects via hooksecurefunc(ContainerFrameItemButton_OnModifiedClick) without taint
    ContainerFrameItemButton_OnModifiedClick(_bagBtn1, "LeftButton")
    assert(_dragReceived == "0:1", "Alt+LMB bag item must select 0:1 in Valdris! got=" .. tostring(_dragReceived))

    -- Alt+Click PaperDoll HeadSlot (inv 1) -> must skip Enchanting Bag 1, unequip into normal bag [0][2], pause ibAutoEquip, and select 0:2!
    _dragReceived = nil
    local _pdBtnHead = { GetID = function() return 1 end }
    PaperDollItemSlotButton_OnModifiedClick(_pdBtnHead, "LeftButton")
    assert(_bag19[0][2] == "item:63001:0:0:0:0:0:0" and not _bag19[1][1] and _dragReceived == "0:2",
        "Equipped item must unequip into general bag 0:2 (skipping specialty bag 1) and fill Valdris slot! got=" .. tostring(_dragReceived))
    AP:SetSetting("ibAutoEquip", true)
    local canEqVal, reasonEqVal = AP:CanItemBankAutoEquipNow(false)
    assert(canEqVal == false and reasonEqVal == "valdris", "Auto-equip must pause briefly after unequipping item to Valdris! got=" .. tostring(reasonEqVal))
    AP:SetSetting("ibAutoEquip", false)

    -- Result relocation check: upgrade [0][2], server moves item to [0][3] -> forgeBag clears stale [0][2] and updates [0][3]=1!
    AP.forgeBag[0][2] = 0
    _G._SENT_SRV = {}
    _G._TIME = _G._TIME + 5.0
    AP:StartValdrisAutoUpgrade() -- [0][2] 63001 or [0][1] 63002; head 63001 has ilvl 258 > 245 so [0][2] first!
    assert(_G._SENT_SRV[1].body == "0:2", "Expected ilvl 258 unequipped helm 0:2 first, got: " .. tostring(_G._SENT_SRV[1].body))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:2:9901:63001:0:0:1:10:0\t\tШлем", "WHISPER", "TestHero")
    _G._TickAll(0.10)
    -- Simulate server relocating recreated 63001 from 0:2 -> 0:3!
    _bag19[0][2] = nil
    _bag19[0][3] = "item:63001:0:0:0:0:0:0"
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:3:63001:0:1:9902\tГотово", "WHISPER", "TestHero")
    assert(AP.forgeBag[0][2] == nil and AP.forgeBag[0][3] == 1,
        "ASMSG_IPROG_RESULT relocation must clear empty 0:2 and set 0:3=1! got 0:2=" .. tostring(AP.forgeBag[0][2]) .. " 0:3=" .. tostring(AP.forgeBag[0][3]))
    AP:StopValdrisAutoUpgrade()

    -- Bank item picker & ACMSG_IB_TAKE -> bag slot -> Валдрис selection test!
    ResetIBScenario({
        { guid = 7771, entry = 63005, forge = 2, flags = 49, link = "item:63005:0:0:0:0:0:0" },
    })
    MOCK_ITEMS[63005] = { name="Кольцо из ИБ 2/3", q=4, ilvl=264, loc="INVTYPE_FINGER", doneMaxForge=2 }
    _bag19 = { [0] = {}, [1] = {} }
    AP.forgeBag = { [0] = {}, [1] = {} }
    local bankList = AP:GetValdrisPickerItems("bank", "")
    assert(#bankList == 1 and bankList[1].isBank and bankList[1].ibGuid == 7771 and bankList[1].forge == 2,
        "Picker bank filter must list Item Bank item 63005! got=" .. tostring(#bankList))
    _dragReceived = nil
    _G._SENT_ADDON = {}
    local okBk, rBk = AP:PickBankItemForValdris(7771, "item:63005:0:0:0:0:0:0", 2)
    assert(okBk and rBk == "waiting_bag", "PickBankItemForValdris must send ACMSG_IB_TAKE and wait for BAG_UPDATE! got=" .. tostring(rBk))
    assert(_G._SENT_ADDON[1].prefix == "ACMSG_IB_TAKE" and _G._SENT_ADDON[1].body == "7771", "Expected ACMSG_IB_TAKE 7771")
    -- Simulate server delivering 63005 into bag [0][3] via BAG_UPDATE!
    _bag19[0][3] = "item:63005:0:0:0:0:0:0"
    _G._FireEvent("BAG_UPDATE", 0)
    assert(AP.forgeBag[0][3] == 2 and _dragReceived == "0:3",
        "Bank item take + BAG_UPDATE must sync forgeBag=2 and select 0:3 in Valdris! got drag=" .. tostring(_dragReceived) .. " forge=" .. tostring(AP.forgeBag[0][3]))

    -- Test 20: Mor'Kel exact 855-item catalog (T9 843..880 + T10 883..901, incl. 48640 Turalyon Triumph gloves + uncached Bank IB + persistent 21 cache) & Auto-Upgrade pull/return
    do
        local mkCount = 0
        for _ in pairs(AP.MORKEL_ITEMS or {}) do mkCount = mkCount + 1 end
        assert(mkCount == 855, "Expected exact 855 Mor'Kel T9/T10 items in AP.MORKEL_ITEMS! got=" .. tostring(mkCount))
        assert(AP.MORKEL_ITEMS[48640] and AP.MORKEL_ITEMS[47753] and AP.MORKEL_ITEMS[48250] and AP.MORKEL_ITEMS[50094] and AP.MORKEL_ITEMS[51284],
            "Key T9/T10 items (incl. 48640) must be present in AP.MORKEL_ITEMS!")
    end
    _G._TIME = _G._TIME + 5.0
    ResetIBScenario({
        { guid = 8801, entry = 48640, forge = 0, flags = 49, link = "item:48640:0:0:0:0:0:0" }, -- Mor'Kel T9 Turalyon Triumph gloves in IB -> skipped BEFORE ACMSG_IB_TAKE!
        { guid = 8803, entry = 50094, forge = 0, flags = 49, link = "item:50094:0:0:0:0:0:0" }, -- Uncached Mor'Kel T10 item in IB (no MOCK_ITEMS!) -> still classified morkel & skipped without warm!
        { guid = 8802, entry = 63021, forge = 0, flags = 49, link = "item:63021:0:0:0:0:0:0" }, -- Non-set wrist in IB -> auto-pulled, upgraded 0->1, then returned to IB!
    })
    MOCK_ITEMS[48640] = { name="Боевые рукавицы триумфа Туралиона", q=4, ilvl=245, loc="INVTYPE_HAND", doneMaxForge=0 }
    MOCK_ITEMS[63021] = { name="Наручи несетовые", q=4, ilvl=264, loc="INVTYPE_WRIST", doneMaxForge=0 }
    MOCK_ITEMS[63022] = { name="Особый пояс 21", q=4, ilvl=251, loc="INVTYPE_WAIST", doneMaxForge=0 }

    _bag19 = { [0] = { [1] = "item:63022:0:0:0:0:0:0" }, [1] = {} }
    AP.forgeBag = { [0] = { [1] = 0 }, [1] = {} }
    AttuneParserDB.valdrisKnownSkip = nil

    -- Direct Bank/Equipped/Bag guards must refuse Mor'Kel 48640 without ACMSG_IB_TAKE, unequip, or slot selection!
    _G._SENT_ADDON = {}
    local okBkMk, rBkMk = AP:PickBankItemForValdris(8801, "item:48640:0:0:0:0:0:0", 0)
    assert(okBkMk == false and tostring(rBkMk):find("другой мастер", 1, true) and #_G._SENT_ADDON == 0,
        "PickBankItemForValdris must refuse Mor'Kel 48640 before ACMSG_IB_TAKE! got=" .. tostring(rBkMk))
    local oldEq10 = MOCK_EQUIP[10]
    MOCK_EQUIP[10] = "item:48640:0:0:0:0:0:0"
    _dragReceived = nil
    local okEqMk, rEqMk = AP:PickEquippedItemForValdris(10)
    assert(okEqMk == false and tostring(rEqMk):find("другой мастер", 1, true) and MOCK_EQUIP[10] == "item:48640:0:0:0:0:0:0" and _dragReceived == nil,
        "PickEquippedItemForValdris must refuse equipped Mor'Kel 48640 without unequipping! got=" .. tostring(rEqMk))
    MOCK_EQUIP[10] = oldEq10
    _bag19[0][2] = "item:48640:0:0:0:0:0:0"
    local okBgMk, rBgMk = AP:PickBagItemForValdris(0, 2)
    assert(okBgMk == false and tostring(rBgMk):find("другой мастер", 1, true) and _dragReceived == nil,
        "PickBagItemForValdris must refuse bag Mor'Kel 48640 on Progression tab! got=" .. tostring(rBgMk))
    _bag19[0][2] = nil

    -- Check Picker hides Mor'Kel items (48640 & uncached 50094) completely on Progression tab AND GetValdrisCandidates excludes both!
    local pk20 = AP:GetValdrisPickerItems("bank", "")
    local mkFound, nonMkFound = false, false
    for _, it in ipairs(pk20) do
        if it.eid == 48640 or it.eid == 50094 then mkFound = true end
        if it.eid == 63021 then nonMkFound = true end
    end
    assert(not mkFound and nonMkFound,
        "Mor'Kel items (48640 / 50094) must NOT be shown in Valdris Picker list while non-Morkel 63021 stays! mkFound=" .. tostring(mkFound))

    local cands20, tot20, warm20 = AP:GetValdrisCandidates(1) -- maxTier=1
    assert(tot20 == 2 and not warm20 and cands20[1].eid == 63022 and cands20[2].isBank and cands20[2].eid == 63021,
        "Candidates must exclude Mor'Kel 48640/50094 without warming and put bag 63022 before bank 63021! got tot=" .. tostring(tot20) .. " warm=" .. tostring(warm20))

    -- Check Forge icon badges/borders ("как в сумке или на герое сразу") & UTF-8 safe item name display in AP_ValdrisPickerFrame!
    MOCK_ITEMS[63024] = { name="Перстень закаленного воина", q=4, ilvl=258, loc="INVTYPE_FINGER", doneMaxForge=1 }
    MOCK_ITEMS[63025] = { name="Наплечные щитки триумфального повелителя длинного имени Плети", q=4, ilvl=251, loc="INVTYPE_SHOULDER", doneMaxForge=0 }
    _bag19[0][2] = "item:63024:0:0:0:0:0:0"
    _bag19[0][3] = "item:63025:0:0:0:0:0:0"
    AP.forgeBag[0][2] = 1 -- Epic tier 1!
    local _ipf4 = _G.ItemProgressFrame or CreateFrame("Frame", "ItemProgressFrame")
    _ipf4:Show()
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_OPEN", "1", "WHISPER", "TestHero")
    if _G.AP_ValdrisAutoBar and _G.AP_ValdrisAutoBar.pickBtn and _G.AP_ValdrisAutoBar.pickBtn._scripts and _G.AP_ValdrisAutoBar.pickBtn._scripts.OnClick then
        _G.AP_ValdrisAutoBar.pickBtn._scripts.OnClick(_G.AP_ValdrisAutoBar.pickBtn, "LeftButton")
    end
    local pf20 = _G.AP_ValdrisPickerFrame
    assert(pf20 and pf20:IsShown() and pf20.rows[1], "Picker must open on pickBtn click!")
    local forgedRow, fullCyrRow, longCropRow, anyMkRow = nil, nil, nil, false
    for ri = 1, 8 do
        local rw = pf20.rows[ri]
        if rw and rw:IsShown() and rw.itemData then
            if rw.itemData.eid == 48640 or rw.itemData.eid == 50094 then anyMkRow = true end
            if rw.itemData.eid == 63024 then forgedRow = rw; fullCyrRow = rw.nameFs:GetText()
            elseif rw.itemData.eid == 63025 then longCropRow = rw.nameFs:GetText() end
        end
    end
    assert(not anyMkRow, "UI Picker rows must not render Mor'Kel items on Progression tab!")
    assert(fullCyrRow == "Перстень закаленного воина", "Clean name without [T1] clutter must stay intact! got=" .. tostring(fullCyrRow))
    assert(forgedRow and forgedRow.forgeBadge and forgedRow.forgeBadge:IsShown()
        and tostring(forgedRow.forgeBadge._tex):find("attune_epic", 1, true),
        "Forged item in Picker must render Custom_Attune attune_epic corner badge!")
    assert(forgedRow.absChk and forgedRow.absChk:IsShown(), "Ready/absorbed item must show ReadyCheck checkmark on icon!")
    assert(forgedRow.iconBox and forgedRow.iconBox._borderColor and math.abs(forgedRow.iconBox._borderColor[1] - 0.733) < 0.02,
        "Forged item border must match Epic tier color!")
    assert(forgedRow.subFs:GetText():find("Эпический", 1, true), "Sub-line must label current forge tier Эпический!")
    -- Test live FORGE_UPDATED sync bumps 63024 from Epic (1) -> Legendary (2) immediately in open Picker!
    MOCK_ITEMS[63024].doneMaxForge = 2
    AP.forgeBag[0][2] = 2
    AP:Fire("FORGE_UPDATED", "ASMSG_FORGE_MAP")
    local forgedRow2 = nil
    for ri = 1, 8 do
        local rw = pf20.rows[ri]
        if rw and rw:IsShown() and rw.itemData and rw.itemData.eid == 63024 then forgedRow2 = rw; break end
    end
    assert(forgedRow2 and forgedRow2.forgeBadge._tex and tostring(forgedRow2.forgeBadge._tex):find("attune_legendary", 1, true),
        "FORGE_UPDATED must immediately update Picker corner badge to attune_legendary!")
    assert(forgedRow2.subFs:GetText():find("Легендарный", 1, true), "Sub-line must update to Легендарный!")
    -- Check longCropRow ends with '..' on a clean UTF-8 boundary (each continuation byte 128..191 follows lead byte)
    assert(longCropRow and longCropRow:sub(-2) == "..", "Overlong name must end with '..'! got=" .. tostring(longCropRow))
    local cutPrefix = longCropRow:sub(1, #longCropRow - 2)
    local lastByte = cutPrefix:byte(#cutPrefix)
    assert(not (lastByte >= 192), "UTF-8 lead byte must NEVER be left dangling before '..'! lastByte=" .. tostring(lastByte))
    pf20:Hide()
    _bag19[0][2] = nil
    _bag19[0][3] = nil
    AP.forgeBag[0][2] = nil

    -- Step 1: starts with 63022 -> server returns st=21 (Mor'Kel) -> persists valdrisKnownSkip[63022]=21, then pulls 63021 from IB!
    AP:SetValdrisMaxTier(1)
    _G._TIME = _G._TIME + 1.0
    _G._SENT_SRV = {}
    _G._SENT_ADDON = {}
    AP:StartValdrisAutoUpgrade()
    assert(_G._SENT_SRV[1].prefix == "ACMSG_IPROG_QUERY" and _G._SENT_SRV[1].body == "0:1", "Expected query 0:1 first")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:1:9022:63022:0:0:1:0:21\t\tПояс", "WHISPER", "TestHero")
    assert(AttuneParserDB.valdrisKnownSkip and AttuneParserDB.valdrisKnownSkip[63022] == 21, "st=21 must persist in valdrisKnownSkip!")
    _G._TickAll(0.45)
    -- Now Auto-Upgrade should have pulled 8802 (63021) via ACMSG_IB_TAKE!
    assert(_G._SENT_ADDON[#_G._SENT_ADDON].prefix == "ACMSG_IB_TAKE" and _G._SENT_ADDON[#_G._SENT_ADDON].body == "8802",
        "Auto-Upgrade must automatically take 8802 from Item Bank! got=" .. tostring(_G._SENT_ADDON[#_G._SENT_ADDON].prefix))
    -- Deliver 63021 to [0][2], query -> status 0 -> immediately sends DO -> RESULT -> stop -> returns 0:2 via ACMSG_IB_PUT "255:24"!
    _G.PRIME_ItemBank.items = { { guid = 8801, entry = 48640, forge = 0, flags = 49, link = "item:48640:0:0:0:0:0:0" } }
    _bag19[0][2] = "item:63021:0:0:0:0:0:0"
    _G._FireEvent("BAG_UPDATE", 0)
    _G._TickAll(0.45)
    assert(_G._SENT_SRV[#_G._SENT_SRV].prefix == "ACMSG_IPROG_QUERY" and _G._SENT_SRV[#_G._SENT_SRV].body == "0:2",
        "After IB item arrives in 0:2, must query 0:2 after anti-flood gap! got=" .. tostring(_G._SENT_SRV[#_G._SENT_SRV].body))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:2:8802:63021:0:0:1:10:0\t\tНаручи", "WHISPER", "TestHero")
    assert(_G._SENT_SRV[#_G._SENT_SRV].prefix == "ACMSG_IPROG_DO" and _G._SENT_SRV[#_G._SENT_SRV].body == "0:2:8802",
        "When cooldown elapsed, INFO st=0 must immediately fire ACMSG_IPROG_DO without extra tick delay! got=" .. tostring(_G._SENT_SRV[#_G._SENT_SRV].prefix))
    local doSentAt20 = _G._TIME
    _G._TIME = _G._TIME + 0.15
    local resultAt20 = _G._TIME
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:2:63021:0:1:9099\tГотово", "WHISPER", "TestHero")
    assert(AP.serverSync.valdris.nextDoAt and math.abs(AP.serverSync.valdris.nextDoAt - (resultAt20 + 3.15)) < 0.05,
        "Cooldown nextDoAt must anchor to RESULT arrival time + safe margin (not DO send time)! got diff=" .. tostring((AP.serverSync.valdris.nextDoAt or 0) - resultAt20))
    -- No FORGE_MAP in AP_CORE_SHIM: the echoed source is not proof of arrival.
    _G._TickAll(0.35)
    assert(AP.serverSync.valdris.pendingRelocate, "Do not return the source before the bag event!")
    _G._TickAll(2.2)
    assert(AP.forgeBag[0][2] == 1 and _G._SENT_ADDON[#_G._SENT_ADDON].prefix == "ACMSG_IB_PUT" and _G._SENT_ADDON[#_G._SENT_ADDON].body == "255:24",
        "Done bank item 0:2 must return via ACMSG_IB_PUT 255:24 after anti-flood gap! got=" .. tostring(_G._SENT_ADDON[#_G._SENT_ADDON].prefix) .. ":" .. tostring(_G._SENT_ADDON[#_G._SENT_ADDON].body))

    AP:SetValdrisMaxTier(3)
    AttuneParserDB.valdrisKnownSkip = nil

    -- Check CanItemBankAutoEquipNow waits while pendingBankReturn is active (even if window just closed!)
    AP:SetSetting("ibAutoEquip", true)
    _ipf19:Hide()
    AP.serverSync.valdris.pendingBankReturn = { entry = 63021, bag = 0, slot = 2, at = _G._TIME }
    local okAE, rAE = AP:CanItemBankAutoEquipNow(false)
    assert(not okAE and rAE == "valdris", "AutoEquip must wait for Valdris pendingBankReturn! got " .. tostring(rAE))
    AP.serverSync.valdris.pendingBankReturn = nil
    AP:SetSetting("ibAutoEquip", false)
    _ipf19:Show()

    -- Bugfix test: PairedSlotSafe 2H weapon in bag must NOT break unabsorbed Off-Hand/Shield (non-TG)!
    ResetIBScenario({})
    MOCK_EQUIP[16] = "item:63010:0:0:0:0:0:0"
    MOCK_EQUIP[17] = "item:63011:0:0:0:0:0:0"
    MOCK_ITEMS[63010] = { name="Меч 1H погл.", q=4, ilvl=245, loc="INVTYPE_WEAPON", doneMaxForge=0 }
    MOCK_ITEMS[63011] = { name="Щит непогл.", q=4, ilvl=245, loc="INVTYPE_SHIELD", done=false, doneMaxForge=-1 }
    MOCK_ITEMS[63012] = { name="Двуруч непогл.", q=4, ilvl=264, loc="INVTYPE_2HWEAPON", done=false, doneMaxForge=-1 }
    _bag19 = { [0] = { [1] = "item:63012:0:0:0:0:0:0" } }
    AP.forgeBag = { [0] = { [1] = 0 } }
    _G.IsAltKeyDown = function() return false end
    _ipf19:Hide()
    _G.ItemProgressFrame = nil
    _G._TIME = _G._TIME + 5.0
    AP:SetSetting("ibAutoEquip", true)
    local ok2H, r2H = AP:RunItemBankAutoEquip(false)
    assert(not ok2H and (r2H == "no_candidates" or r2H == "ib_empty") and GetInventoryItemLink("player", 17) == "item:63011:0:0:0:0:0:0",
        "2H weapon in bag must NOT unequip unabsorbed Shield in SecondaryHandSlot! got ok=" .. tostring(ok2H) .. " r=" .. tostring(r2H))
    AP:SetSetting("ibAutoEquip", false)

    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerNumFreeSlots = nil
    _G.GetContainerItemLink = function() return nil end

    -- Suite 21: Pass 3 Audit Regressions (CustomAttuneAbsorbedTier -1, TG EvaluateIBPlan & Staff PairedSlotSafe, IBRes pendingBankReturn/Take, alertOn)
    -- 21a: TalorianTP_ScanAbsorbedItems with CustomAttuneAbsorbedTier == -1 MUST NOT treat item as absorbed!
    MOCK_ITEMS[77001] = { name="Непогл. грудак", q=4, ilvl=245, loc="INVTYPE_CHEST", done=false, doneMaxForge=-1 }
    MOCK_ITEMS[77002] = { name="Лег. шлем", q=4, ilvl=264, loc="INVTYPE_HEAD", done=true, doneMaxForge=2 }
    local _origAbsTier = _G.CustomAttuneAbsorbedTier
    local _origProg = _G.CustomAttuneProgress
    local _origTierFn = _G.CustomAttuneTier
    local _origPac = _G.PrimeAttuneCore
    _G.CustomAttuneProgress = nil
    _G.CustomAttuneTier = nil
    _G.CustomAttuneAbsorbedTier = function(eid, sfx)
        if eid == 77001 then return -1 end
        if eid == 77002 then return 2 end
        return -1
    end
    _G.PrimeAttuneCore = { absorbedCache = {}, forgeTierCache = {} }
    local _bag21 = { [0] = { [1] = "item:77001:0:0:0:0:0:0", [2] = "item:77002:0:0:0:0:0:0" } }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
    _G.GetContainerItemLink = function(b, s) return _bag21[b] and _bag21[b][s] end
    AP.forgeBag = { [0] = { [1] = 0, [2] = 2 } }
    local _origSrvSt = AP.GetItemServerStatus
    AP.GetItemServerStatus = function(self, eid, sfx)
        if eid == 77001 or eid == 77002 then return nil end
        if _origSrvSt then return _origSrvSt(self, eid, sfx) end
        return nil
    end
    TalorianTP_ScanAbsorbedItems()
    assert(_G.PrimeAttuneCore.absorbedCache[77001] == nil, "CustomAttuneAbsorbedTier(-1) MUST NOT mark item 77001 absorbed!")
    assert(_G.PrimeAttuneCore.forgeTierCache[77001] == nil, "CustomAttuneAbsorbedTier(-1) MUST NOT cache forgeTier for 77001!")
    assert(_G.PrimeAttuneCore.forgeTierCache[77002] == 3,
        "Absorbed tier 2 item 77002 must cache uiTier=3 (Legend), got " .. tostring(_G.PrimeAttuneCore.forgeTierCache[77002]))
    AP.GetItemServerStatus = _origSrvSt
    _G.CustomAttuneAbsorbedTier = _origAbsTier
    _G.CustomAttuneProgress = _origProg
    _G.CustomAttuneTier = _origTierFn
    _G.PrimeAttuneCore = _origPac
    _G.GetContainerNumSlots = function() return 0 end
    _G.GetContainerItemLink = function() return nil end

    -- 21b: EvaluateIBPlan supports Warrior Titan's Grip 2H in SecondaryHandSlot AND PairedSlotSafe blocks 2H Staff when OH busy!
    _G._TIME = _G._TIME + 5.0
    local _origKnown21 = _G.IsSpellKnown
    local _origPlSp21 = _G.IsPlayerSpell
    _G.IsSpellKnown = function() return false end
    _G.IsPlayerSpell = function(sp) return sp == 46917 end
    ResetIBScenario({
        { guid = 9701, entry = 60033, forge = 0, flags = 49, link = "item:60033:0:0:0:0:0:0" }, -- Двуручные мечи
        { guid = 9702, entry = 60032, forge = 0, flags = 49, link = "item:60032:0:0:0:0:0:0" }, -- Посохи (not TG!)
    })
    MOCK_EQUIP[16] = "item:60030:0:0:0:0:0:0" -- busy MH 2H
    MOCK_EQUIP[17] = nil                     -- empty OH
    MOCK_ITEMS[60030].done = false
    MOCK_ITEMS[60032].done = false
    MOCK_ITEMS[60033].done = false
    AP:SetSetting("ibAutoEquip", true)
    local ok21b, r21b, c21b = AP:RunItemBankAutoEquip(true)
    assert(ok21b == true and c21b and c21b.guid == 9701,
        "EvaluateIBPlan must equip TG 2H sword 9701 into empty OH, skipping Staff 9702! got ok=" .. tostring(ok21b) .. " r=" .. tostring(r21b))

    _G._TIME = _G._TIME + 5.0
    MOCK_ITEMS[60034] = { name="Меч 1H погл.", q=4, ilvl=232, loc="INVTYPE_WEAPON", done=true }
    ResetIBScenario({
        { guid = 9703, entry = 60032, forge = 0, flags = 49, link = "item:60032:0:0:0:0:0:0" }, -- Посох
    })
    MOCK_EQUIP[16] = "item:60034:0:0:0:0:0:0" -- replaceable MH
    MOCK_EQUIP[17] = "item:63011:0:0:0:0:0:0" -- busy Shield in OH!
    local ok21b2, r21b2 = AP:RunItemBankAutoEquip(true)
    assert(not ok21b2 and r21b2 == "no_candidates",
        "PairedSlotSafe must reject 2H Staff from IB when Warrior has TG + busy OH shield! got " .. tostring(ok21b2) .. " r=" .. tostring(r21b2))
    AP:SetSetting("ibAutoEquip", false)
    _G.IsSpellKnown = _origKnown21
    _G.IsPlayerSpell = _origPlSp21

    -- 21c: SS.onIBRes Valdris pendingBankReturn & pendingBankTake fail + GetDisperseSummary alertOn=false
    AP.serverSync.valdris.pendingBankReturn = { entry = 63021, bag = 0, slot = 2, at = _G._TIME }
    AP.serverSync.valdris.running = false
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tput", "WHISPER", "TestHero")
    assert(AP.serverSync.valdris.pendingBankReturn == nil, "ASMSG_IB_RES put ok must clear Valdris pendingBankReturn!")

    AP.serverSync.valdris.pendingBankTake = { guid = 9901, entry = 63021, forge = 1, at = _G._TIME }
    AP.serverSync.valdris.skip = {}
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "5\tНет места", "WHISPER", "TestHero")
    assert(AP.serverSync.valdris.pendingBankTake == nil and AP.serverSync.valdris.skip["ib:9901:1"] == 5,
        "ASMSG_IB_RES failed take must mark ib:9901:1 in valdris.skip!")

    local _origDspAlert = _G.PRIME_Disperse.alertOn
    _G.PRIME_Disperse.alertOn = false
    assert(AP:GetDisperseSummary().alertOn == false, "GetDisperseSummary must respect PRIME_Disperse.alertOn == false!")
    _G.PRIME_Disperse.alertOn = _origDspAlert

    return "ALL_21_SUITES_PASSED"
    ''')
    print("LUPA RESULT:", res)
    assert res == "ALL_21_SUITES_PASSED"
    lua.execute(r'''
        local AP = AttuneParser
        AP:OpenUI("summary")
        local help = AttuneParserFrame.tabPanels.summary._c2._xpHelpBtn
        help._scripts.OnEnter(help)
        local hf = AP_XPHelpFrame
        hf.tabs.forge._scripts.OnClick(hf.tabs.forge)
        hf.forgeSwitch._scripts.OnClick(hf.forgeSwitch)
        assert(hf.rows[5][5]:GetText():find("30-35%", 1, true))
        hf.closeBtn._scripts.OnClick(hf.closeBtn)
        AttuneParserFrame:Hide()
    ''')
    run_suite_21de(lua)
    res21f = lua.execute(r'''
    -- 21f: TalorianTP windows register once in UISpecialFrames and clear EditBox focus cleanly for ESC
    local ui21f = TalorianTP:OpenUI(4)
    assert(ui21f and ui21f:IsShown() and _G.TalorianMainFrame == ui21f, "TalorianMainFrame must open")
    if _G.TalorianBugLinkEditBox and _G.TalorianBugLinkEditBox.SetFocus then
        _G.TalorianBugLinkEditBox:SetFocus()
        assert(_G.TalorianBugLinkEditBox:HasFocus() == true)
    end
    ui21f:SwitchTab(1)
    if _G.TalorianBugLinkEditBox and _G.TalorianBugLinkEditBox.HasFocus then
        assert(_G.TalorianBugLinkEditBox:HasFocus() == false, "Switching tab must clear bugEdit focus!")
    end
    if TalorianTP_ToggleAnalysisWindow then TalorianTP_ToggleAnalysisWindow() end
    if TalorianTP_ToggleTopWindow then TalorianTP_ToggleTopWindow() end
    local seenSpecial = {}
    for _, nm in ipairs(_G.UISpecialFrames or {}) do
        seenSpecial[nm] = (seenSpecial[nm] or 0) + 1
    end
    assert(seenSpecial["TalorianMainFrame"] == 1, "TalorianMainFrame must be registered once in UISpecialFrames!")
    assert(seenSpecial["TalorianAnalysisFrame"] == 1, "TalorianAnalysisFrame must be registered once in UISpecialFrames!")
    assert(seenSpecial["TalorianTopFrame"] == 1, "TalorianTopFrame must be registered once in UISpecialFrames!")
    assert(_G.TalorianAnalysisFrame:IsShown() and _G.TalorianTopFrame:IsShown(), "Analysis & Top windows must open cleanly")
    -- Re-focus on tab 4 then simulate ESC CloseSpecialWindows()
    ui21f:SwitchTab(4)
    if _G.TalorianBugLinkEditBox and _G.TalorianBugLinkEditBox.SetFocus then _G.TalorianBugLinkEditBox:SetFocus() end
    for _, nm in ipairs(_G.UISpecialFrames or {}) do
        local fr = _G[nm]
        if fr and fr:IsShown() then fr:Hide() end
    end
    assert(not ui21f:IsShown(), "ESC CloseSpecialWindows must hide TalorianMainFrame!")
    assert(not _G.TalorianAnalysisFrame:IsShown(), "ESC CloseSpecialWindows must hide TalorianAnalysisFrame!")
    assert(not _G.TalorianTopFrame:IsShown(), "ESC CloseSpecialWindows must hide TalorianTopFrame!")
    if _G.TalorianBugLinkEditBox and _G.TalorianBugLinkEditBox.HasFocus then
        assert(_G.TalorianBugLinkEditBox:HasFocus() == false, "Hiding TalorianMainFrame must clear bugEdit focus!")
    end

    -- 21i: Z-order priority (RaiseFrameFront), Tab 1 & Tab 5 UI polish, and Interactive Zone/Dungeon Item Explorer
    local function tickUpdates21i()
        for _, fr in ipairs(_G._FRAMES) do
            if fr and fr:IsShown() and fr._scripts and fr._scripts.OnUpdate then
                fr._scripts.OnUpdate(fr, 0.05)
            end
        end
    end

    local ui21i = TalorianTP:OpenUI(1)
    assert(ui21i:GetWidth() == 896, "21i: TalorianMainFrame must be widened to 896, got=" .. tostring(ui21i:GetWidth()))
    tickUpdates21i()

    -- Simulate clicking atlasBtn while TalorianMainFrame had Toplevel focus
    ui21i:Raise()
    AttuneParser:OpenUI("top")
    tickUpdates21i()
    assert(_G.AttuneParserFrame and _G.AttuneParserFrame:IsShown(), "21i: AttuneParserFrame must show")
    assert((_G.AttuneParserFrame._raisedAt or 0) > (ui21i._raisedAt or 0),
        "21i: AttuneParserFrame must raise ABOVE TalorianMainFrame on open!")

    -- Already-open buried window must still rise on re-open
    ui21i:Raise()
    AttuneParser:OpenUI("top")
    tickUpdates21i()
    assert((_G.AttuneParserFrame._raisedAt or 0) > (ui21i._raisedAt or 0),
        "21i: Already-shown AttuneParserFrame must raise ABOVE TalorianMainFrame!")

    -- Symmetrically opening Talorian from AttuneParser must raise TalorianMainFrame on top
    AttuneParser:OpenTalorianUI()
    tickUpdates21i()
    assert((ui21i._raisedAt or 0) > (_G.AttuneParserFrame._raisedAt or 0),
        "21i: OpenTalorianUI must raise TalorianMainFrame ABOVE AttuneParserFrame!")

    -- Opening Analysis/Explorer must raise TalorianAnalysisFrame above TalorianMainFrame
    ui21i:Raise()
    TalorianTP_ToggleAnalysisWindow()
    tickUpdates21i()
    local af21i = _G.TalorianAnalysisFrame
    assert(af21i and af21i:IsShown() and (af21i._raisedAt or 0) > (ui21i._raisedAt or 0),
        "21i: TalorianAnalysisFrame must raise ABOVE TalorianMainFrame!")

    -- Verify Interactive Zone/Dungeon Item Explorer populates both left zones and right zone items
    assert(af21i.zoneRows and af21i.zoneRows[1] and af21i.zoneRows[1]:IsShown() and af21i.zoneRows[1].zoneRec,
        "21i: Explorer must populate left raid/dungeon rows!")
    local selTit = af21i.selTitle and af21i.selTitle:GetText() or ""
    assert(selTit:find("Цитадель Ледяной Короны", 1, true),
        "21i: Explorer must default-select active targetRaid! got=" .. tostring(selTit))
    -- Switch status filter to "all" so ICC items appear even if absorbed
    local allStatusBtn = nil
    for _, sb in ipairs(af21i.statusBtns or {}) do
        if sb.id == "all" then allStatusBtn = sb end
    end
    assert(allStatusBtn and allStatusBtn._scripts and allStatusBtn._scripts.OnClick, "21i: expected 'all' status button")
    allStatusBtn._scripts.OnClick(allStatusBtn, "LeftButton")
    assert(af21i.itemRows and af21i.itemRows[1] and af21i.itemRows[1]:IsShown() and af21i.itemRows[1].itemData,
        "21i: Explorer must show interactive item rows in right pane for selected instance!")
    -- Hover row safely triggers GameTooltip without errors
    if af21i.itemRows[1]._scripts and af21i.itemRows[1]._scripts.OnEnter then
        af21i.itemRows[1]._scripts.OnEnter(af21i.itemRows[1])
    end
    -- Click second zone on left and set as Talorian target
    if af21i.zoneRows[2] and af21i.zoneRows[2]:IsShown() and af21i.zoneRows[2]._scripts and af21i.zoneRows[2]._scripts.OnClick then
        local z2Name = af21i.zoneRows[2].zoneRec.dest.name
        af21i.zoneRows[2]._scripts.OnClick(af21i.zoneRows[2])
        assert((af21i.selTitle:GetText() or ""):find(z2Name, 1, true), "21i: clicking zone row must switch selected zone!")
        if af21i.targetBtn and af21i.targetBtn._scripts and af21i.targetBtn._scripts.OnClick then
            af21i.targetBtn._scripts.OnClick(af21i.targetBtn)
            assert(TalorianTP_DB.targetRaid == z2Name, "21i: targetBtn must set TalorianTP_DB.targetRaid!")
        end
    end
    af21i:Hide()
    _G.AttuneParserFrame:Hide()

    -- Tab 5 polish checks: Pepe skin/perk labels, Russian gold format, accurate U torgovtsa label, no old jargon
    ui21i:SwitchTab(5)
    assert(ui21i.tabs and ui21i.tabs[5] and ui21i.tabs[5].txt:GetText() == "Спутники и Наборы",
        "21i: Tab 5 title must be 'Спутники и Наборы'! got=" .. tostring(ui21i.tabs and ui21i.tabs[5] and ui21i.tabs[5].txt:GetText()))
    local _origPepeSel = _G.PrimePepe and _G.PrimePepe.sel
    local _origPepeSlots = _G.PrimePepe and _G.PrimePepe.slots
    if _G.PrimePepe then _G.PrimePepe.sel = 1; _G.PrimePepe.slots = 1 end
    TalorianTP.serverCtrl.gv.balance = 0
    TalorianTP.serverCtrl.pepe.cur = 1
    TalorianTP.serverCtrl.pepe.sel = 1 -- bit 0 -> index 1
    TalorianTP.serverCtrl.pepe.slots = 1
    if ui21i.serverPanel and ui21i.serverPanel.Refresh then ui21i.serverPanel:Refresh() end
    if _G.PrimePepe then _G.PrimePepe.sel = _origPepeSel; _G.PrimePepe.slots = _origPepeSlots end

    -- Check created regions text specifically inside Tab 5 (ui21i.serverPanel)
    local function isInside21i(node, anc)
        local cur = node and node._parent
        while cur do
            if cur == anc then return true end
            cur = cur._parent
        end
        return false
    end
    local sawRuGold, sawRawEnGold, sawBadAutomail, sawMerchPerkLbl, sawPepeClean, sawBareHash1 = false, false, false, false, false, false
    local function checkStr21i(s)
        if type(s) ~= "string" then return end
        if s:find("0 зол.", 1, true) then sawRuGold = true end
        if s:find("0g 00s", 1, true) then sawRawEnGold = true end
        if s:find("Автопродажа:", 1, true) then sawBadAutomail = true end
        if s:find("У торговца:", 1, true) then sawMerchPerkLbl = true end
        if s:find("Облик #1", 1, true) and s:find("+5% Репутация", 1, true) then sawPepeClean = true end
        if s == "#1" then sawBareHash1 = true end
    end
    for _, rg in ipairs(_G._REGIONS or {}) do
        if isInside21i(rg, ui21i.serverPanel) then
            checkStr21i(rg._text)
        end
    end
    assert(sawRuGold and not sawRawEnGold, "21i: GoldVault must display Russian gold ('0 зол.') instead of '0g 00s'!")
    assert(sawMerchPerkLbl and not sawBadAutomail, "21i: Tab 5 must use 'У торговца:' instead of misleading 'Автопродажа:'!")
    assert(sawPepeClean and not sawBareHash1, "21i: Tab 5 Pepe must show 'Облик #1' / '+5% Репутация' instead of bare '#1'! sawPepeClean=" .. tostring(sawPepeClean))
    ui21i:Hide()

    return "SUITE_21F_PASSED"
    ''')
    assert res21f == "SUITE_21F_PASSED"
    print("LUPA 21F:", res21f)
    run_real_attune_parser_core_tests()


SUITE_21DE_LUA = r'''
    local AP = AttuneParser
    -- 21d: EnsureAuctionFrame SetWordWrap colon call (must never emit AucErr!)
    _G._LAST_CHAT = nil
    _G.PrimeAuctionHouseFrame = CreateFrame("Frame", "PrimeAuctionHouseFrame")
    _G.PrimeAuctionHouseFrame:Show()
    AP:SetSetting("showAuctionUI", true)
    AP:SetSetting("aucDocked", true)
    AP:SetSetting("aucFrameOpen", true)
    AP:RefreshAuctionHelper()
    assert(_G.AP_AuctionFrame and _G.AP_AuctionFrame:IsShown(), "AP_AuctionFrame must build cleanly!")
    assert(not tostring(_G._LAST_CHAT or ""):find("AucErr", 1, true),
        "EnsureAuctionFrame must not emit AucErr! got=" .. tostring(_G._LAST_CHAT))
    _G.PrimeAuctionHouseFrame:Hide()
    _G.PrimeAuctionHouseFrame = nil

    -- 21e: Valdris uncached warming returns true + Russian notice (never prints raw 'warming') and caps stubborn uncached IDs!
    _G.PRIME_ItemBank = _G.PRIME_ItemBank or {}
    _G.PRIME_ItemBank.items = {
        { guid = 9951, entry = 63099, forge = 0, flags = 49, link = "item:63099:0:0:0:0:0:0" },
    }
    _G.PRIME_ItemBank.byGuid = { [9951] = _G.PRIME_ItemBank.items[1] }
    local _origGII21 = _G.GetItemInfo
    _G.GetItemInfo = function(x)
        local eid = tonumber(tostring(x):match("(%d+)"))
        if eid == 63099 then return nil end
        return _origGII21(x)
    end
    local ipf21 = CreateFrame("Frame", "ItemProgressFrame")
    ipf21:Show()
    _G.ItemProgressFrame = ipf21
    AP.serverSync.tryHookValdris()
    _G._LAST_CHAT = nil
    local goBtn21 = _G.AP_ValdrisAutoBar and _G.AP_ValdrisAutoBar.goBtn
    assert(goBtn21 and goBtn21._scripts and goBtn21._scripts.OnClick, "Expected goBtn")
    goBtn21._scripts.OnClick(goBtn21, "LeftButton")
    assert(AP.serverSync.valdris.running == true, "Warming click must keep valdris running!")
    assert(not tostring(_G._LAST_CHAT or ""):find("warming", 1, true),
        "goBtn click must NOT print raw 'warming' to chat! got=" .. tostring(_G._LAST_CHAT))
    assert(tostring(_G._LAST_CHAT or ""):find("Загрузка кэша", 1, true),
        "First warming retry should show clean Russian status! got=" .. tostring(_G._LAST_CHAT))
    for _ = 1, 6 do _G._TickAll(0.6) end
    assert(AP.serverSync.valdris.running == false, "Stubborn uncached ID must stop cleanly after warm retry cap!")
    ipf21:Hide()
    _G.ItemProgressFrame = nil
    _G.GetItemInfo = _origGII21

    -- 21g: Сумки и Ковка tab & GetOwnedUpgradeCandidates(..., true) show absorbed items awaiting forge (even when auto-absorb ON)
    local _origGCS21, _origGCL21, _origCAIS21, _origGIL21 = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.CustomAttuneItemStatus, _G.GetInventoryItemLink
    local _origCAP21, _origCAAT21, _origGII21g = _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier, _G.GetItemInfo
    AP.Data.Items = AP.Data.Items or {}
    AP.Data.Items[88802] = "4|4|5|4|251|80|1000|1|0|100|-1|0|7:60,4:40|КованыйПоясТест"
    _G.GetItemInfo = function(x)
        local eid = tonumber(tostring(x):match("(%d+)"))
        if eid == 88802 then return "КованыйПоясТест", "item:88802", 4, 251, 80, "Доспехи", "Латы", 1, "INVTYPE_WAIST", "tex", 1000 end
        return _origGII21g(x)
    end
    _G.CustomAttuneProgress = function(eid, sfx)
        if eid == 88802 then return 0, nil, 0, 0 end
        if _origCAP21 then return _origCAP21(eid, sfx) end
        return nil
    end
    _G.CustomAttuneAbsorbedTier = function(eid, sfx)
        if eid == 88802 then return 0 end
        if _origCAAT21 then return _origCAAT21(eid, sfx) end
        return nil
    end
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        if eid == 88802 then return true, false, 100, true end
        if _origCAIS21 then return _origCAIS21(eid, forge, sfx) end
        return false, false, 0, true
    end
    _G.GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end
    _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "|cffa335ee|Hitem:88802:0:0:0:0:0:0:0:80|h[КованыйПоясТест]|h|r" or nil end
    _G.GetInventoryItemLink = function() return nil end
    _G.PRIME_ItemBank.items = { { guid = 9952, entry = 88802, forge = 0, flags = 49, link = "item:88802:0:0:0:0:0:0" } }
    _G.PRIME_ItemBank.byGuid = { [9952] = _G.PRIME_ItemBank.items[1] }
    if AP.serverSync and AP.serverSync.ib then AP.serverSync.ib.items = _G.PRIME_ItemBank.items end
    AP.forgeBag = { [0] = { [1] = 0 } }
    AP:InvalidateCaches(true)
    local strictC21 = AP:GetOwnedUpgradeCandidates(nil, false)
    local uiC21 = AP:GetOwnedUpgradeCandidates(nil, true)
    local sawStrict88802 = false
    for _, c in ipairs(strictC21) do
        if c.itemId == 88802 then sawStrict88802 = true end
    end
    local sawBag88802, sawIb88802 = false, false
    for _, c in ipairs(uiC21) do
        if c.itemId == 88802 and c.needsForgeUpgrade then
            if c.where == "bag" then sawBag88802 = true end
            if c.where == "itembank" then sawIb88802 = true end
        end
    end
    assert((not sawStrict88802) and sawIb88802 and (AP._isShim or sawBag88802),
        "21g: absorbed uncompleted item 88802 in bag & itembank must show under includeNeedsForge=true and hide in strict mode! sawStrict=" .. tostring(sawStrict88802))
    AP:OpenUI("bags")
    local bagsPanel = AttuneParserFrame and AttuneParserFrame.tabPanels and AttuneParserFrame.tabPanels.bags
    local needMin = AP._isShim and 1 or 2
    assert(bagsPanel and bagsPanel:IsShown() and #(bagsPanel.data or {}) >= needMin,
        "21g: BuildBagsTab must populate rows for needsForge items! count=" .. tostring(bagsPanel and #(bagsPanel.data or {})))
    local sawRow88802Stat = false
    for _, rd in ipairs(bagsPanel.data or {}) do
        if rd.itemId == 88802 and rd.needsForgeUpgrade then sawRow88802Stat = true end
    end
    local foundPotRow = false
    for _, r in ipairs(bagsPanel.rows or {}) do
        local stTxt = (r and r:IsShown() and r.statTxt and r.statTxt:GetText()) or ""
        if stTxt:find("пот.", 1, true) then foundPotRow = true; break end
    end
    assert(sawRow88802Stat and foundPotRow, "21g: bagsPanel must display 88802 as needsForgeUpgrade with potential stats!")
    _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.CustomAttuneItemStatus, _G.GetInventoryItemLink, _G.GetItemInfo =
        _origGCS21, _origGCL21, _origCAIS21, _origGIL21, _origGII21g
    _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier = _origCAP21, _origCAAT21
    _G.PRIME_ItemBank.items = {}
    _G.PRIME_ItemBank.byGuid = {}
    if AP.serverSync and AP.serverSync.ib then AP.serverSync.ib.items = {} end
    AP.forgeBag = {}
    AP:InvalidateCaches(true)

    -- 21h: Mor'Kel T9/T10 exclusion from "Сумки и Ковка" (while keeping non-Mor'Kel sets) + Sets Tab tracker!
    assert(type(AP.MORKEL_SETS) == "table" and #AP.MORKEL_SETS == 57, "21h: expected 57 MorKel sets, got " .. tostring(AP.MORKEL_SETS and #AP.MORKEL_SETS))
    local mkItemCount = 0
    for _ in pairs(AP.MORKEL_ITEMS or {}) do mkItemCount = mkItemCount + 1 end
    assert(mkItemCount == 855, "21h: expected 855 MorKel set items, got " .. tostring(mkItemCount))
    assert(AP:IsMorKelItem(48640) and AP:IsMorKelItem(51170) and (not AP:IsMorKelItem(45320)) and (not AP:IsMorKelItem(88802)),
        "21h: IsMorKelItem mismatch for T9/T10 vs T8/non-set!")

    local _origGCS21h, _origGCL21h, _origCAIS21h, _origGII21h =
        _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.CustomAttuneItemStatus, _G.GetItemInfo
    local _origCAP21h, _origCAAT21h = _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier
    _G.GetContainerNumSlots = function(b) return b == 0 and 4 or 0 end
    _G.GetContainerItemLink = function(b, s)
        if b ~= 0 then return nil end
        if s == 1 then return "|cffa335ee|Hitem:48640:0:0:0:0:0:0:0:80|h[Шлем триумфа Туралиона]|h|r" end
        if s == 2 then return "|cffa335ee|Hitem:51170:0:0:0:0:0:0:0:80|h[Освященный полный шлем клятвы Свету]|h|r" end
        if s == 3 then return "|cffa335ee|Hitem:45320:0:0:0:0:0:0:0:80|h[Латные наплечники Завоевателя эгиды]|h|r" end
        if s == 4 then return "|cffa335ee|Hitem:88802:0:0:0:0:0:0:0:80|h[ТестНеСет]|h|r" end
        return nil
    end
    _G.GetItemInfo = function(arg)
        local id = type(arg) == "number" and arg or tonumber(tostring(arg):match("item:(%d+)"))
        if id == 48640 then return "Шлем триумфа Туралиона", "|cffa335ee|Hitem:48640:0:0:0:0:0:0:0:80|h[Шлем триумфа Туралиона]|h|r", 4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_HEAD", "Interface\\Icons\\INV_Helmet_01", 50000 end
        if id == 51170 then return "Освященный полный шлем клятвы Свету", "|cffa335ee|Hitem:51170:0:0:0:0:0:0:0:80|h[Освященный полный шлем клятвы Свету]|h|r", 4, 264, 80, "Доспехи", "Латы", 1, "INVTYPE_HEAD", "Interface\\Icons\\INV_Helmet_02", 50000 end
        if id == 45320 then return "Латные наплечники Завоевателя эгиды", "|cffa335ee|Hitem:45320:0:0:0:0:0:0:0:80|h[Латные наплечники Завоевателя эгиды]|h|r", 4, 226, 80, "Доспехи", "Латы", 1, "INVTYPE_SHOULDER", "Interface\\Icons\\INV_Shoulder_01", 50000 end
        if id == 88802 then return "ТестНеСет", "|cffa335ee|Hitem:88802:0:0:0:0:0:0:0:80|h[ТестНеСет]|h|r", 4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "Interface\\Icons\\INV_Chest_Chain", 50000 end
        if _origGII21h then return _origGII21h(arg) end
        return nil
    end
    _G.CustomAttuneProgress = function(eid, sfx)
        if eid == 51170 then return nil end
        if eid == 48640 or eid == 45320 or eid == 88802 then return 0, nil, 0, 0 end
        if _origCAP21h then return _origCAP21h(eid, sfx) end
        return nil
    end
    _G.CustomAttuneAbsorbedTier = function(eid, sfx)
        if eid == 51170 then return -1 end
        if eid == 48640 or eid == 45320 or eid == 88802 then return 0 end
        if _origCAAT21h then return _origCAAT21h(eid, sfx) end
        return nil
    end
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        if eid == 51170 then return false, false, 0, true end
        if eid == 48640 or eid == 45320 or eid == 88802 then return true, false, 100, true end
        if _origCAIS21h then return _origCAIS21h(eid, forge, sfx) end
        return false, false, 0, true
    end
    _G.PRIME_ItemBank.items = {
        { guid = 99101, entry = 51170, suffix = 0, perm = 0, g1 = 0, g2 = 0, g3 = 0, forge = 0, tier = 0, flags = 1, added = 1, dsp = 0, link = "item:51170:0:0:0:0:0:0" },
        { guid = 99102, entry = 48640, suffix = 0, perm = 0, g1 = 0, g2 = 0, g3 = 0, forge = 0, tier = 0, flags = 1, added = 1, dsp = 0, link = "item:48640:0:0:0:0:0:0" },
        { guid = 99103, entry = 45320, suffix = 0, perm = 0, g1 = 0, g2 = 0, g3 = 0, forge = 0, tier = 0, flags = 1, added = 1, dsp = 0, link = "item:45320:0:0:0:0:0:0" },
        { guid = 99104, entry = 88802, suffix = 0, perm = 0, g1 = 0, g2 = 0, g3 = 0, forge = 0, tier = 0, flags = 1, added = 1, dsp = 0, link = "item:88802:0:0:0:0:0:0" },
    }
    _G.PRIME_ItemBank.byGuid = {
        [99101] = _G.PRIME_ItemBank.items[1], [99102] = _G.PRIME_ItemBank.items[2],
        [99103] = _G.PRIME_ItemBank.items[3], [99104] = _G.PRIME_ItemBank.items[4],
    }
    AP.forgeBag = { [0] = { [1] = 0, [3] = 0, [4] = 0 } }
    if AP.serverSync and AP.serverSync.ib then AP.serverSync.ib.items = _G.PRIME_ItemBank.items end
    AP:InvalidateCaches(true)

    AP:OpenUI("bags")
    local bagsPanel21h = AttuneParserFrame and AttuneParserFrame.tabPanels and AttuneParserFrame.tabPanels.bags
    local sawMkBag, saw45320Bag, saw88802Bag = false, false, false
    for _, rd in ipairs((bagsPanel21h and bagsPanel21h.data) or {}) do
        if rd.itemId == 48640 or rd.itemId == 51170 then sawMkBag = true end
        if rd.itemId == 45320 then saw45320Bag = true end
        if rd.itemId == 88802 then saw88802Bag = true end
    end
    assert((not sawMkBag) and saw45320Bag and saw88802Bag,
        "21h: BuildBagsTab must hide MorKel sets (48640/51170) while keeping non-MorKel set 45320 and 88802! mk=" .. tostring(sawMkBag) .. " t8=" .. tostring(saw45320Bag) .. " n8=" .. tostring(saw88802Bag))

    local progAll = AP:GetMorKelSetsProgress({ classFilter = "ALL" })
    assert(progAll and #progAll.groups == 171 and progAll.totalPieces == 855,
        "21h: GetMorKelSetsProgress(ALL) must return 171 groups / 855 pieces! got g=" .. tostring(progAll and #progAll.groups) .. " p=" .. tostring(progAll and progAll.totalPieces))
    local found48640Slot, found51170Slot = nil, nil
    for _, g in ipairs(progAll.groups) do
        for _, it in ipairs(g.items or {}) do
            if it.eid == 48640 then found48640Slot = it end
            if it.eid == 51170 then found51170Slot = it end
        end
    end
    assert(found48640Slot and found48640Slot.owned and found48640Slot.curPct == (AP.TIER_PCT[0] or 20),
        "21h: 48640 must appear in MorKel progress as owned at 20%! got=" .. tostring(found48640Slot and found48640Slot.curPct))
    assert(found51170Slot and found51170Slot.owned and (found51170Slot.curPct or 0) == 0,
        "21h: 51170 must appear in MorKel progress as owned unabsorbed!")

    local progPl = AP:GetMorKelSetsProgress({ classFilter = "HERO" })
    assert(progPl and #progPl.groups >= 12, "21h: HERO class filter (WARRIOR Alliance) must match >= 12 sub-tier groups! got=" .. tostring(progPl and #progPl.groups))
    for _, g in ipairs(progPl.groups) do
        assert(g.cls == "WARRIOR", "21h: HERO classFilter leaked non-WARRIOR set: " .. tostring(g.cls))
    end

    AP:OpenUI("sets")
    local setsPanel21h = AttuneParserFrame and AttuneParserFrame.tabPanels and AttuneParserFrame.tabPanels.sets
    assert(setsPanel21h and setsPanel21h:IsShown() and #(setsPanel21h.groups or {}) >= 4 and #(setsPanel21h.slots or {}) >= 5,
        "21h: BuildSetsTab did not render groups/slots! g=" .. tostring(setsPanel21h and #(setsPanel21h.groups or {})) .. " s=" .. tostring(setsPanel21h and #(setsPanel21h.slots or {})))

    _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.CustomAttuneItemStatus, _G.GetItemInfo =
        _origGCS21h, _origGCL21h, _origCAIS21h, _origGII21h
    _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier = _origCAP21h, _origCAAT21h
    _G.PRIME_ItemBank.items = {}
    _G.PRIME_ItemBank.byGuid = {}
    if AP.serverSync and AP.serverSync.ib then AP.serverSync.ib.items = {} end
    AP.forgeBag = {}
    AP:InvalidateCaches(true)

    -- 21i: Valdris sort modes (default / worst / ilvl_asc / ilvl_desc / qual_desc / stats_asc / stats_desc)
    -- Every mode yields a distinct permutation across (q2,150,45st,T1), (q3,219,190st,T0), (q4,264,120st,T0), (q4,200,280st,T0)
    local _oGCS21i, _oGCL21i, _oGII21i = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetItemInfo
    local _oCAIS21i, _oCAP21i, _oCAAT21i = _G.CustomAttuneItemStatus, _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier
    local _bag21i = {
        [1] = "item:99503:0:0:0:0:0:0", -- Epic q4, ilvl 264, 120 stats, T0
        [2] = "item:99502:0:0:0:0:0:0", -- Rare q3, ilvl 219, 190 stats, T0
        [3] = "item:99504:0:0:0:0:0:0", -- Epic q4, ilvl 200, 280 stats, T0
        [4] = "item:99501:0:0:0:0:0:0", -- Uncommon q2, ilvl 150, 45 stats, T1
    }
    local _meta21i = {
        [99501] = { name = "Зеленый пояс новичка", q = 2, ilvl = 150, loc = "INVTYPE_WAIST", stats = "5:20,7:25", coreSum = 45, forge = 1 },
        [99502] = { name = "Синий пояс ветерана", q = 3, ilvl = 219, loc = "INVTYPE_WAIST", stats = "5:90,7:100", coreSum = 190, forge = 0 },
        [99503] = { name = "Эпический пояс стойкости", q = 4, ilvl = 264, loc = "INVTYPE_WAIST", stats = "5:60,7:60", coreSum = 120, forge = 0 },
        [99504] = { name = "Эпический пояс мощи", q = 4, ilvl = 200, loc = "INVTYPE_WAIST", stats = "5:140,7:140", coreSum = 280, forge = 0 },
    }
    local _oGIS21i = AP.GetItemStats
    if type(_oGIS21i) ~= "function" then
        AP.GetItemStats = function(self, eid)
            local md = _meta21i[tonumber(eid)]
            if md and md.coreSum then return {}, md.coreSum, 150, 0 end
            return {}, 0, 0, 0
        end
    end
    AP.Data = AP.Data or {}
    AP.Data.Items = AP.Data.Items or {}
    for eid, md in pairs(_meta21i) do
        AP.Data.Items[eid] = string.format("4|1|6|%d|%d|80|150|1|0|0|-1|0|%s|%s", md.q, md.ilvl, md.stats, md.name)
        if AP._mem and AP._mem.itemMetaCache then AP._mem.itemMetaCache[eid] = nil end
    end
    _G.GetContainerNumSlots = function(b) return b == 0 and 6 or 0 end
    _G.GetContainerItemLink = function(b, s) return b == 0 and _bag21i[s] or nil end
    _G.GetItemInfo = function(arg)
        local eid = tonumber(tostring(arg):match("item:(%d+)")) or tonumber(arg)
        local md = eid and _meta21i[eid]
        if md then
            return md.name, "|cffa335ee|Hitem:" .. eid .. ":0:0:0:0:0:0:0:80|h[" .. md.name .. "]|h|r",
                md.q, md.ilvl, 80, "Доспехи", "Латы", 1, md.loc, "Interface\\Icons\\INV_Belt_01", 1000
        end
        if _oGII21i then return _oGII21i(arg) end
        return nil
    end
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        local md = _meta21i[eid]
        if md then
            local f = tonumber(forge) or 0
            return (f <= (md.forge or 0)), false, 100, true
        end
        if _oCAIS21i then return _oCAIS21i(eid, forge, sfx) end
        return false, false, 0, true
    end
    _G.CustomAttuneAbsorbedTier = function(eid)
        if _meta21i[eid] then return _meta21i[eid].forge or 0 end
        if _oCAAT21i then return _oCAAT21i(eid) end
        return -1
    end
    _G.CustomAttuneProgress = function(eid)
        if _meta21i[eid] then return 0, nil, 0, 0 end
        if _oCAP21i then return _oCAP21i(eid) end
        return nil
    end
    AP.forgeBag = { [0] = { [1] = 0, [2] = 0, [3] = 0, [4] = 1 } }
    if AP.serverSync and AP.serverSync.valdris then
        AP.serverSync.valdris.skip = {}
        AP.serverSync.valdris.blockedByTier = {}
    end
    AP:InvalidateCaches(true)

    local function OrderStr(list)
        local t = {}
        for i = 1, #list do t[#t + 1] = tostring(list[i].eid) end
        return table.concat(t, ",")
    end

    local expectedOrders = {
        default    = "99503,99502,99504,99501",
        worst      = "99501,99502,99504,99503",
        ilvl_asc   = "99501,99504,99502,99503",
        ilvl_desc  = "99503,99502,99504,99501",
        qual_desc  = "99503,99504,99502,99501",
        stats_asc  = "99501,99503,99502,99504",
        stats_desc = "99504,99502,99503,99501",
    }
    for mode, wantOrder in pairs(expectedOrders) do
        AP:SetValdrisSort(mode)
        local cands = AP:GetValdrisCandidates(3)
        local pItems = AP:GetValdrisPickerItems("bags", "")
        assert(OrderStr(cands) == wantOrder,
            "21i GetValdrisCandidates order mismatch for '" .. mode .. "': want=" .. wantOrder .. " got=" .. OrderStr(cands))
        assert(OrderStr(pItems) == wantOrder,
            "21i GetValdrisPickerItems order mismatch for '" .. mode .. "': want=" .. wantOrder .. " got=" .. OrderStr(pItems))
    end

    -- Test Valdris bar + picker sort UI interaction & menu synchronization
    local ipf21i = _G.ItemProgressFrame or CreateFrame("Frame", "ItemProgressFrame")
    ipf21i:Show()
    AP:SetSetting("showValdrisBar", true)
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_OPEN", "1", "WHISPER", "TestHero")
    local vb21i = _G.AP_ValdrisAutoBar
    assert(vb21i and vb21i.sortBtn and vb21i.pickBtn, "21i AP_ValdrisAutoBar must expose sortBtn!")
    vb21i.pickBtn._scripts.OnClick(vb21i.pickBtn, "LeftButton")
    local pf21i = _G.AP_ValdrisPickerFrame
    assert(pf21i and pf21i:IsShown() and pf21i.sortBtn, "21i AP_ValdrisPickerFrame must expose sortBtn!")

    -- Open dropdown menu from bar sortBtn, choose "worst" (row 2), verify both UIs and next auto-upgrade candidate switch to 99501!
    vb21i.sortBtn._scripts.OnClick(vb21i.sortBtn, "LeftButton")
    local sm21i = _G.AP_ValdrisSortMenu
    assert(sm21i and sm21i:IsShown() and sm21i.rows and sm21i.rows[2], "21i LKM on sortBtn must open AP_ValdrisSortMenu!")
    assert(sm21i:GetFrameStrata() == "FULLSCREEN_DIALOG" and sm21i:GetFrameLevel() < 100
        and sm21i.rows[1]:GetFrameLevel() > sm21i:GetFrameLevel()
        and sm21i.closeBtn and sm21i.closeBtn:GetFrameLevel() > sm21i:GetFrameLevel(),
        "21i AP_ValdrisSortMenu buttons and closeBtn must sit at higher FrameLevel than menu backdrop and < 100!")
    sm21i.rows[2]._scripts.OnClick(sm21i.rows[2], "LeftButton")
    assert(not sm21i:IsShown() and AP:GetValdrisSort() == "worst", "21i Selecting menu row 2 must activate 'worst' sort and close menu!")
    assert(pf21i.rows[1].itemData and pf21i.rows[1].itemData.eid == 99501,
        "21i Picker row 1 must update immediately to cheapest green item 99501! got=" .. tostring(pf21i.rows[1].itemData and pf21i.rows[1].itemData.eid))
    assert(pf21i.rows[1].subFs:GetText():find("45 ст.", 1, true), "21i Picker row subFs must display item core stats ('45 ст.')!")
    assert(AP:GetValdrisUpgradeSummary().nextCand.eid == 99501, "21i Auto-upgrade queue nextCand must prioritize 99501 under 'worst'!")
    assert(vb21i.sortBtn.label:GetText():find("Худш", 1, true) and pf21i.sortBtn.label:GetText():find("Худш", 1, true),
        "21i Both bar and picker sortBtn labels must sync to 'Худш'!")

    -- PKM on picker sortBtn cycles to next mode (ilvl_asc)
    pf21i.sortBtn._scripts.OnClick(pf21i.sortBtn, "RightButton")
    assert(AP:GetValdrisSort() == "ilvl_asc" and pf21i.rows[2].itemData.eid == 99504,
        "21i PKM on sortBtn must cycle to 'ilvl_asc'!")

    -- Slash command /ap forge sort stats_desc switches sort & auto-upgrade queue to highest stats (99504)
    SlashCmdList["ATTUNEPARSER"]("forge sort stats_desc")
    assert(AP:GetValdrisSort() == "stats_desc" and AP:GetValdrisUpgradeSummary().nextCand.eid == 99504,
        "21i /ap forge sort stats_desc must prioritize highest-stat item 99504!")

    -- Click-outside overlay dismisses AP_ValdrisSortMenu, and pickBtn also closes it
    vb21i.sortBtn._scripts.OnClick(vb21i.sortBtn, "LeftButton")
    local dm21i = _G.AP_ValdrisSortDismiss
    assert(sm21i:IsShown() and dm21i and dm21i:IsShown(), "21i Opening sort menu must show AP_ValdrisSortDismiss!")
    dm21i._scripts.OnClick(dm21i, "LeftButton")
    assert(not sm21i:IsShown() and not dm21i:IsShown(), "21i Clicking outside overlay must hide sort menu & overlay!")
    vb21i.sortBtn._scripts.OnClick(vb21i.sortBtn, "LeftButton")
    assert(sm21i:IsShown(), "21i Sort menu must reopen")
    vb21i.pickBtn._scripts.OnClick(vb21i.pickBtn, "LeftButton")
    assert(not sm21i:IsShown() and not dm21i:IsShown(), "21i Clicking pickBtn must hide AP_ValdrisSortMenu!")

    -- Bugfixes #1 & #2: ASMSG_IPROG_OPEN preSlot survives OnShow & manual ASMSG_IPROG_RESULT updates forgeBag
    ipf21i:Hide()
    ipf21i:Show()
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_OPEN", "1\t255:24", "WHISPER", "TestHero")
    _G._TickAll(0.1)
    assert(AP.serverSync.valdris.lastPicked and AP.serverSync.valdris.lastPicked.bag == 0 and AP.serverSync.valdris.lastPicked.slot == 2,
        "21i ASMSG_IPROG_OPEN normalized 255:24 -> 0:2 must populate lastPicked!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:2:99502:0:1:0\tOk", "WHISPER", "TestHero")
    assert(AP.forgeBag[0][2] == 1, "21i Manual ASMSG_IPROG_RESULT must update AP.forgeBag[0][2] to 1! got=" .. tostring(AP.forgeBag[0][2]))

    -- Restore clean 21i state
    pf21i:Hide()
    AP:SetValdrisSort("default")
    AP.GetItemStats = _oGIS21i
    for eid in pairs(_meta21i) do
        AP.Data.Items[eid] = nil
        if AP._mem and AP._mem.itemMetaCache then AP._mem.itemMetaCache[eid] = nil end
    end
    _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetItemInfo = _oGCS21i, _oGCL21i, _oGII21i
    _G.CustomAttuneItemStatus, _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier = _oCAIS21i, _oCAP21i, _oCAAT21i
    AP.forgeBag = {}
    AP:InvalidateCaches(true)
    return "SUITE_21DE_PASSED"
'''


def run_suite_21de(lua_rt):
    res21d = lua_rt.execute(SUITE_21DE_LUA)
    assert res21d == "SUITE_21DE_PASSED"
    print("LUPA 21D/E:", res21d)

def run_real_attune_parser_core_tests():
    lua2 = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua2.execute(WOW_SHIM)
    lua2.execute(r'''
    function IsQuestFlaggedCompleted() return false end
    function GetAuctionItemInfo(listType, idx)
        if idx == 1 then
            -- Standard WoW 3.3.5a 13-value return: buyout at #9, itemId at #17 is nil!
            return "Сапоги льда", "tex", 1, 4, true, 80, 100000, 5000, 987654, 0, nil, "Seller", 0
        end
        return nil
    end
    function GetAuctionItemLink(listType, idx)
        if idx == 1 then
            return "|cffa335ee|Hitem:40384:0:0:0:0:0:0:0:80|h[Сапоги льда]|h|r"
        end
        return nil
    end
    AuctionFrameBrowse = { IsShown = function() return true end }
    BrowseScrollFrame = {}
    NUM_BROWSE_TO_DISPLAY = 8
    FauxScrollFrame_GetOffset = function() return 0 end
    ''')
    modules = ap_toc_rels()
    for rel in modules:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua2.execute(fh.read())
    res2 = lua2.execute(r'''
    local AP = AttuneParser
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")
    -- Test A: Standard 3.3.5a GetAuctionItemInfo (13 args, #17 nil) fallback to GetAuctionItemLink & #9 buyout
    AP.auctionForge["40384:987654:1"] = 1
    local cands = AP:GetAuctionForgeCandidates()
    assert(#cands == 1 and cands[1].itemId == 40384 and cands[1].buyout == 987654 and cands[1].lotTier == 1,
        "Standard 3.3.5a AH candidate fallback failed! count=" .. tostring(#cands))

    -- Test B: GetRecommendations({ excludeHeavyQuests = false }) must NOT fall back to true setting!
    AP.Data.Zones = AP.Data.Zones or {}
    AP.Data.ZoneItems = AP.Data.ZoneItems or {}
    AP.Data.Sources = AP.Data.Sources or {}
    AP.Data.Zones[999001] = { name = "HeavyQuestTestZone", exp = 3, isRaid = false }
    AP.Data.ZoneItems[999001] = { 88801 }
    AP.Data.Items[88801] = "4|4|5|4|245|80|1000|1|0|999001|-1|0|7:50,4:50|ТестТяжКв"
    AP.Data.Sources[88801] = "4:99001:999001:0:1:0:8:0"
    AP:InvalidateCaches(false)
    AP:SetSetting("excludeHeavyQuests", true)
    local rTrue = AP:GetRecommendations({ mode = "combined", scope = "hero", excludeHeavyQuests = true, limit = 500 })
    local rFalse = AP:GetRecommendations({ mode = "combined", scope = "hero", excludeHeavyQuests = false, limit = 500 })
    local sawT, sawF = false, false
    for _, z in ipairs(rTrue) do if z.zoneId == 999001 then sawT = true end end
    for _, z in ipairs(rFalse) do if z.zoneId == 999001 and (z.newCount or 0) == 1 then sawF = true end end
    assert((not sawT) and sawF,
        "GetRecommendations(excludeHeavyQuests=false) must override excludeHeavyQuests=true setting! sawT=" .. tostring(sawT) .. " sawF=" .. tostring(sawF))

    -- Test C: Elixirs (900211 Эликсир двойного опыта vs Эликсир поглощения) & Guild Attune Perk Bonus
    local _auras = {
        { name = "Дар Пятницы", sid = 900205 },
        { name = "Эликсир двойного опыта", sid = 900211 },
    }
    _G.UnitAura = function(u, idx, flt)
        local a = _auras[idx]
        if a then return a.name, "", "tex", 0, nil, 3600, 100, nil, nil, nil, a.sid end
        return nil
    end
    _G.IsInGuild = function() return true end
    _G.GetGuildXP = function() return nil end
    local gift1 = AP:GetActiveDailyGift(true)
    local eq1 = AP:GetEquippedAttuneProgress()
    assert(gift1.hasElixir == false and gift1.hasExpElixir == true and eq1.hasExpElixir == true and eq1.xpMult == 1 and eq1.guildKnown == false,
        "900211 must set hasExpElixir=true without faking attune xpMult, and unloaded guild must set guildKnown=false!")

    _G.GetGuildXP = function() return 15 end
    _G.GetGuildNumPerks = function() return 1 end
    _G.GetGuildPerks = function(i) return 88899, 10 end
    _G.GetSpellLink = function(id) return "spell:" .. id end
    local _origTipSetH = AttuneParserScanTip.SetHyperlink
    local _origTipNL = AttuneParserScanTip.NumLines
    local _origTipClear = AttuneParserScanTip.ClearLines
    function AttuneParserScanTip:ClearLines() _G.AttuneParserScanTipTextLeft1 = nil end
    function AttuneParserScanTip:SetHyperlink(lk)
        if lk == "spell:88899" then
            _G.AttuneParserScanTipTextLeft1 = { GetText = function() return "Увеличивает опыт поглощения на 10%." end }
            self._nl = 1
        end
    end
    function AttuneParserScanTip:NumLines() return self._nl or 0 end
    local eq2 = AP:GetEquippedAttuneProgress()
    assert(eq2.guildKnown == true and eq2.guildPct == 10 and math.abs(eq2.xpMult - 1.1) < 0.001,
        "Guild perk scan must resolve +10%! got guildPct=" .. tostring(eq2.guildPct) .. " xpMult=" .. tostring(eq2.xpMult))
    AttuneParserScanTip.SetHyperlink = _origTipSetH
    AttuneParserScanTip.NumLines = _origTipNL
    AttuneParserScanTip.ClearLines = _origTipClear

    -- Test D: Loaded but disabled TalorianTP_DB.enabled=false MUST NOT display "TalorianTP не загружен"!
    _G.TalorianTP = { OpenUI = function() end }
    _G.TalorianTP_DB = { enabled = false }
    AP:RegisterTalorianBridge({
        HasPet = function() return true, true end,
        IsAvailable = function() return false end,
        OpenUI = function() return true end,
    })
    local talL, talEn, talAct, talOff = AP:GetTalorianStatus()
    assert(talL == true and talEn == false and talAct == false and talOff == false, "GetTalorianStatus mismatch!")
    AP:OpenUI("summary")
    assert(AttuneParserFrame and AttuneParserFrame:IsShown() and AttuneParserFrame.talBtn:IsShown(),
        "Header talBtn must stay visible when TalorianTP is loaded (even if disabled in /ttp)!")
    local c1Txt = AttuneParserFrame.tabPanels.summary._testBody1
    local hdrTxt = AttuneParserFrame.subText:GetText()
    assert(type(hdrTxt) == "string" and hdrTxt:find("Выкл", 1, true) and not hdrTxt:find("Автономный режим", 1, true),
        "Header must show disabled-in-ttp instead of Автономный режим! got=" .. tostring(hdrTxt))

    -- Test E (21g core): Core BuildBagsTab & GetOwnedUpgradeCandidates(nil, true) show forge-pending items when auto-absorb is ON
    local _oGCS, _oGCL, _oCAIS, _oCAP, _oCAAT = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.CustomAttuneItemStatus, _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier
    _G.GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end
    _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "|cffa335ee|Hitem:88801:0:0:0:0:0:0:0:80|h[ТестТяжКв]|h|r" or nil end
    _G.CustomAttuneProgress = function(eid, sfx)
        if eid == 88801 then return 0, nil, 0, 0 end
        if _oCAP then return _oCAP(eid, sfx) end
        return nil
    end
    _G.CustomAttuneAbsorbedTier = function(eid, sfx)
        if eid == 88801 then return 0 end
        if _oCAAT then return _oCAAT(eid, sfx) end
        return nil
    end
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        if eid == 88801 then return true, false, 100, true end
        return false, false, 0, true
    end
    AP.forgeBag = { [0] = { [1] = 0 } }
    AP:InvalidateCaches(true)
    local sc = AP:GetOwnedUpgradeCandidates(nil, false)
    local uc = AP:GetOwnedUpgradeCandidates(nil, true)
    assert(#sc == 0 and #uc == 1 and uc[1].itemId == 88801 and uc[1].needsForgeUpgrade == true,
        "Core GetOwnedUpgradeCandidates(nil, true) must include forge-pending 88801! #sc=" .. #sc .. " #uc=" .. #uc)
    AP:OpenUI("bags")
    local bp = AttuneParserFrame and AttuneParserFrame.tabPanels and AttuneParserFrame.tabPanels.bags
    assert(bp and #(bp.data or {}) == 1 and bp.rows[1].statTxt:GetText():find("пот.", 1, true),
        "Core BuildBagsTab must display forge-pending bag item!")
    _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.CustomAttuneItemStatus, _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier = _oGCS, _oGCL, _oCAIS, _oCAP, _oCAAT
    AP.forgeBag = {}
    AP:InvalidateCaches(true)

    _G._RAISE_SEQ = 100
    AP:OpenUI("top")
    for _, fr in ipairs(_G._FRAMES) do
        if fr and fr:IsShown() and fr._scripts and fr._scripts.OnUpdate then fr._scripts.OnUpdate(fr, 0.05) end
    end
    assert((_G.AttuneParserFrame._raisedAt or 0) > 100, "Core AP:OpenUI must call Raise() on AttuneParserFrame!")

    AP.serverAttuneLoaded = true
    -- Test F (21j core): Zone icons, Kind/Dungeon filter fix, Difficulty selector, and Attune vs Paragon XP rules
    assert(AP.FormatMult(1.25) == "1.25" and AP.FormatMult(1.2) == "1.2" and AP.FormatMult(2.0) == "2" and AP.FormatMult(3.75) == "3.75",
        "AP.FormatMult must preserve exact decimals without 2-sig-digit truncation!")
    assert(AP:GetZoneIcon(4812, true, true) == "Interface\\Icons\\Achievement_Boss_LichKing", "Missing ICC icon in AP.ZONE_ICONS")
    assert(AP:GetZoneIcon(4809, false, true) == "Interface\\Icons\\Achievement_Dungeon_Icecrown_ForgeofSouls", "Missing FoS icon in AP.ZONE_ICONS")
    local _oUL = _G.UnitLevel
    _G.UnitLevel = function() return 80 end
    AP:SetSetting("topMode", "new")
    AP:SetSetting("kindFilter", "All")
    AP:SetSetting("diffFilter", 0)
    AP:InvalidateCaches(true)
    AP:OpenUI("top")
    local tp = AttuneParserFrame and AttuneParserFrame.tabPanels and AttuneParserFrame.tabPanels.top
    assert(tp and tp._kindBtn and tp._diffBtn, "TopTab must expose _kindBtn and _diffBtn!")
    -- Click Kind once -> Raid, click again -> Dungeon
    tp._kindBtn._scripts.OnClick(tp._kindBtn, "LeftButton")
    assert(AP:GetSetting("kindFilter") == "Raid", "First Kind click must switch to Raid")
    assert(#(tp.data or {}) > 0, "Raid list must not be empty")
    for _, rowD in ipairs(tp.data) do
        assert(rowD.kind == "zone" and rowD.zone.isRaid == true, "Raid filter must only return raids!")
    end
    tp._kindBtn._scripts.OnClick(tp._kindBtn, "LeftButton")
    assert(AP:GetSetting("kindFilter") == "Dungeon", "Second Kind click must switch to Dungeon")
    assert(#(tp.data or {}) > 0, "Dungeon list must not be empty")
    for _, rowD in ipairs(tp.data) do
        assert(rowD.kind == "zone" and rowD.zone.isRaid == false,
            "Dungeon filter must NEVER leak raids (false or nil regression)! leaked=" .. tostring(rowD.zone.zoneName))
    end
    assert(tp.rows[1] and tp.rows[1].ic and tp.rows[1].ic._tex and tp.rows[1].ic._tex:find("Interface\\Icons\\", 1, true),
        "Top row must render zone icon texture! got=" .. tostring(tp.rows[1] and tp.rows[1].ic and tp.rows[1].ic._tex))
    assert(tp.rows[1].progTxt:GetText():find("%%", 1, false), "Top row progress bar must show pct text!")
    -- Switch to All and cycle diff to 4 (25 heroic)
    tp._kindBtn._scripts.OnClick(tp._kindBtn, "LeftButton")
    assert(AP:GetSetting("kindFilter") == "All")
    AP:SetSetting("diffFilter", 4)
    tp.RefreshData()
    assert(#(tp.data or {}) > 0, "25H diffFilter must return 4-diff raids")
    for _, rowD in ipairs(tp.data) do
        assert((rowD.zone.maxDiffs or 1) >= 4, "25H diffFilter must exclude 1-diff/2-diff instances! got=" .. tostring(rowD.zone.zoneName))
    end
    assert(tp.rows[1].subTxt:GetText():find("25 гер", 1, true), "Top row subline must reflect active 25 гер difficulty filter!")
    AP:SetSetting("diffFilter", 0)

    -- Attune vs Paragon XP rules: Sat + Attune Elixir ADD (x3) * Guild 25% = x3.75; Paragon x2 buffs DO NOT stack (>1 gives x2 only + warning)
    local _oUA, _oSD, _oMW, _oGP = _G.UnitAura, _G.serverData, AP.mentorWhere, AP.guildAttuneBonusPct
    local mockAuras = {
        { "Дар Субботы", 900206 },
        { "Эликсир поглощения предметов", 900210 },
        { "Эликсир двойного опыта", 900211 },
        { "Благословение новичка", 1040174 },
    }
    _G.UnitAura = function(unit, idx, flt)
        local a = (unit == "player") and mockAuras[idx] or nil
        if not a then return nil end
        return a[1], "", "Interface\\Icons\\INV_Misc_QuestionMark", 1, nil, 3600, 0, "player", false, false, a[2]
    end
    _G.serverData = { level = 120, experience = 500, expMax = 2000, stats = { [19] = 50 }, dlvl = 4, dlvlBonus = 25, mapXP = 50 }
    AP.mentorWhere = { v2 = true, gift = 1, elixir = 1, guildPct = 25 }
    AP.guildAttuneBonusPct = 25
    local eqXP = AP:GetEquippedAttuneProgress()
    assert(math.abs((eqXP.xpMult or 0) - 3.75) < 0.001, "Attune XP must be (1+1+1)*1.25 = 3.75! got=" .. tostring(eqXP.xpMult))
    local px = AP:GetParagonXPBreakdown()
    assert(px.paragonX2Mult == 2 and px.paragonX2Wasted == true, "Multiple x2 Paragon sources must stay x2 and flag overlap!")
    assert(px.paragonDlvl == 4 and px.paragonDlvlName == "Титаническая" and px.paragonDlvlBonus == 25 and px.paragonDlvlChatBonus == 200, "Must expose live dlvl & dlvlBonus!")
    assert(math.abs((px.paragonMobMult or 0) - 1.5625) < 0.001, "Paragon mob mult with x2 + 25% perk + 25% dlvl + 0.5 mapXP must be 1.5625! got=" .. tostring(px.paragonMobMult))
    AP:OpenUI("summary")
    local sp = AttuneParserFrame and AttuneParserFrame.tabPanels and AttuneParserFrame.tabPanels.summary
    local c2Txt = sp and sp._c2 and sp._c2.body and sp._c2.body:GetText() or ""
    assert(c2Txt:find("375", 1, true) and c2Txt:find("Гильдия +25%", 1, true), "Card 2 must show the 375 XP quest award and Гильдия +25%! got=" .. c2Txt)
    assert(not c2Txt:find("x1.56", 1, true) and c2Txt:find("Титаническая +25%", 1, true) and c2Txt:find("в этой зоне 50% опыта", 1, true) and c2Txt:find("удвоение действует один раз", 1, true), "Card 2 must show live dlvlBonus, mapXP & non-stacking notice! got=" .. c2Txt)
    assert(c2Txt:find("0 зол.", 1, true) and not c2Txt:find("~0g", 1, true), "Card 2 must use зол. instead of ~0g!")
    assert(c2Txt:find("Нет данных для расчёта", 1, true) and not c2Txt:find("поглощены на 100%", 1, true), "Unknown item progress must not imply completion!")
    sp._c2._xpHelpBtn._scripts.OnEnter(sp._c2._xpHelpBtn)
    local hf = _G.AP_XPHelpFrame
    assert(hf and hf:IsShown(), "Hovering Правила опыта (?) must open opaque AP_XPHelpFrame!")
    assert(hf.page.id == "items" and hf.rows[3][3]:GetText():find("375", 1, true))
    sp._c2._xpHelpBtn._scripts.OnLeave(sp._c2._xpHelpBtn)
    for i = 1, 5 do _TickAll(0.1) end
    assert(not hf:IsShown(), "OnLeave must hide unpinned help after the mouse transfer interval")
    sp._c2._xpHelpBtn._scripts.OnClick(sp._c2._xpHelpBtn)
    assert(hf:IsShown() and hf.pinned, "Clicking help must pin the popup")
    hf.tabs.dungeons._scripts.OnClick(hf.tabs.dungeons)
    assert(hf.intro:GetText():find("В чате показан бонус героя", 1, true))
    for i, expected in ipairs({30, 60, 120, 200}) do
        serverData.dlvl = i
        assert(AP:GetParagonXPBreakdown().paragonDlvlChatBonus == expected, "Character XP table mismatch")
    end
    hf.tabs.paragon._scripts.OnClick(hf.tabs.paragon)
    local hTxt = hf.intro:GetText()
    assert(hTxt:find("в этой зоне 50% опыта", 1, true) and not hTxt:find("1040174", 1, true),
        "Help must show the actual map effect without internal spell IDs")
    assert(px.paragonX2Sources[2] == "Благословение новичка", "Recognize the newbie blessing")
    sp._c2._xpHelpBtn._scripts.OnLeave(sp._c2._xpHelpBtn)
    assert(hf:IsShown(), "OnLeave must keep pinned help popup visible!")
    hf.closeBtn._scripts.OnClick(hf.closeBtn)
    assert(not hf:IsShown() and not hf.pinned, "Closing help popup must hide and unpin!")
    _G.UnitAura, _G.serverData, AP.mentorWhere, AP.guildAttuneBonusPct, _G.UnitLevel = _oUA, _oSD, _oMW, _oGP, _oUL

    -- Test G (21k core audit fixes): GetItemHyperlink full-link 2nd return, BuildItemTooltip real SetHyperlink,
    -- StartBackgroundScan restart after completion, ASMSG_FORGE_MAP stale forgeByEntry reset, HIGH strata
    local gl, gr = AP:GetItemHyperlink(50603, "|cffa335ee|Hitem:50603:0:0:0:0:0:0:0:80|h[Тест]|h|r")
    assert(gl and gr == "item:50603:0:0:0:0:0:0:0:80", "GetItemHyperlink must extract rawItemStr from full |Hitem link! got=" .. tostring(gr))
    local tipCalled = nil
    local mockTip = {
        ClearLines = function() end,
        SetHyperlink = function(self, s) tipCalled = s end,
        NumLines = function() return 3 end,
        AddLine = function() end,
        AddDoubleLine = function() end,
    }
    AP:BuildItemTooltip(mockTip, 50603, { link = gl, name = "Тест", quality = 4 })
    assert(tipCalled == "item:50603:0:0:0:0:0:0:0:80", "BuildItemTooltip must invoke SetHyperlink on full hyperlink!")

    assert(AttuneParserFrame and AttuneParserFrame:GetFrameStrata() == "HIGH", "AttuneParserFrame must use HIGH strata!")
    local scan1 = AP:StartBackgroundScan()
    AP:StopBackgroundScan()
    local scan2 = AP:StartBackgroundScan()
    assert(type(scan1) == "number" and type(scan2) == "number", "StartBackgroundScan must remain restartable")

    AP.forgeByEntry[77701] = 3
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_FORGE_MAP", "E:1:2", "UNKNOWN", UnitName("player"))
    assert(AP.forgeMapLoaded == true and AP.forgeByEntry[77701] == nil, "ASMSG_FORGE_MAP must clear stale AP.forgeByEntry!")

    return "REAL_AP_CORE_PASSED"
    ''')
    print("REAL AP CORE RESULT:", res2)
    assert res2 == "REAL_AP_CORE_PASSED"

def run_standalone_integrations_tests():
    lua3 = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua3.execute(WOW_SHIM)
    lua3.execute(r'''
    _G.ResourceBank = { usedEntries = 0, maxEntries = 120, contents = {} }
    _G.PRIME_ItemBank = { items = {}, byGuid = {}, cap = 100 }
    ''')
    for rel in [
        *ap_toc_rels(),
    ]:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua3.execute(fh.read())
    lua3.execute(r'''
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")
    AttuneParser:OpenUI("top")
    AttuneParser:OpenUI("summary")
    AttuneParser:OpenUI("bags")
    AttuneParser:OpenUI("sets")
    AttuneParser:OpenUI("settings")
    AttuneParser:OpenUI("server")

    -- Interactive scrollbar tests (buttons, track click, thumb drag)
    local apFrame = _G.AttuneParserFrame
    assert(apFrame and apFrame.tabPanels and apFrame.tabPanels.top and apFrame.tabPanels.top.sf, "Expected top tab scroll frame")
    local topSf = apFrame.tabPanels.top.sf
    topSf:SetTotal(40, false)
    assert(topSf._bar:IsShown() and topSf.offset == 0, "Scroll bar must show when total > visCount")
    -- Mouse click down+up+click on dn must step ONCE (not double)
    local prevStep = topSf._dn._step
    topSf._dn._scripts.OnMouseDown(topSf._dn, "LeftButton")
    topSf._dn._scripts.OnMouseUp(topSf._dn, "LeftButton")
    topSf._dn._scripts.OnClick(topSf._dn, "LeftButton")
    assert(topSf.offset == prevStep, "Down button click must step once! got=" .. tostring(topSf.offset))
    -- Hold-to-repeat while button is held down
    topSf._dn._scripts.OnMouseDown(topSf._dn, "LeftButton")
    _G._TickAll(0.30)
    _G._TickAll(0.08)
    topSf._dn._scripts.OnMouseUp(topSf._dn, "LeftButton")
    topSf._dn._scripts.OnClick(topSf._dn, "LeftButton")
    assert(topSf.offset > prevStep * 2, "Holding down button must repeat scroll! got=" .. tostring(topSf.offset))
    -- Programmatic OnClick on up steps back up cleanly
    local beforeUp = topSf.offset
    topSf._up._scripts.OnClick(topSf._up, "LeftButton")
    assert(topSf.offset == beforeUp - prevStep, "Up button OnClick must decrease offset! got=" .. tostring(topSf.offset))
    -- Dragging thumb with mouse
    local _oGCP = _G.GetCursorPosition
    local curY = 300
    _G.GetCursorPosition = function() return 500, curY end
    topSf:_ScrollTo(0)
    topSf._thumb._scripts.OnMouseDown(topSf._thumb, "LeftButton")
    curY = 120
    _G._TickAll(0.05)
    local draggedOff = topSf.offset
    assert(draggedOff >= 10, "Dragging thumb downward must advance offset! got=" .. tostring(draggedOff))
    topSf._thumb._scripts.OnMouseUp(topSf._thumb, "LeftButton")
    curY = 10
    _G._TickAll(0.05)
    assert(topSf.offset == draggedOff, "Offset must stay fixed after thumb OnMouseUp! got=" .. tostring(topSf.offset))
    -- Track click near top jumps toward 0
    curY = (topSf._bar:GetTop() or 376) - 24
    topSf._bar._scripts.OnMouseDown(topSf._bar, "LeftButton")
    topSf._bar._scripts.OnMouseUp(topSf._bar, "LeftButton")
    assert(topSf.offset < draggedOff, "Clicking upper scrollbar track must jump offset toward 0! got=" .. tostring(topSf.offset))
    _G.GetCursorPosition = _oGCP

    -- Suite 22 (AttuneParser): Modular UI blocks, dynamic reflow, Valdris bar toggle & first-run wizard
    local AP = AttuneParser
    assert(_G.AP_OnboardingFrame and _G.AP_OnboardingFrame:IsShown(),
        "First-run AP:OpenUI on fresh DB must show AP_OnboardingFrame!")
    local wfAP = _G.AP_OnboardingFrame
    assert(wfAP.rows and wfAP.rows[1] and wfAP.rows[1]:IsShown(), "AP Onboarding wizard must populate block rows!")
    -- Toggle Valdris bar off & Summary cards / Bags action bar / Tabs / Server sections via AP API + Wizard
    AP:SetSetting("showValdrisBar", false)
    _G._FireEvent("ADDON_LOADED", "PrimeProgress")
    if _G.AP_ValdrisAutoBar then
        assert(not _G.AP_ValdrisAutoBar:IsShown(), "AP_ValdrisAutoBar must stay hidden when showValdrisBar == false!")
    end
    AP:SetBlockEnabled("blkTabSets", false)
    AP:SetBlockEnabled("blkHeaderLinks", false)
    AP:OpenUI("sets")
    assert(apFrame.activeTab == "top", "Disabled tab sets must fallback to 'top'! got=" .. tostring(apFrame.activeTab))
    assert(not apFrame.tabBtns.sets:IsShown(), "Disabled sets tab button must hide!")
    assert(not apFrame.claimBtn:IsShown() and not apFrame.ejBtn:IsShown(), "Disabled header links must hide cleanly!")

    -- Summary card dynamic reflow: hiding 3 of 4 cards expands the 1 remaining card to full 744 width
    AP:SetBlockEnabled("blkSumCatalog", true)
    AP:SetBlockEnabled("blkSumGiftsDust", false)
    AP:SetBlockEnabled("blkSumParagonAuto", false)
    AP:SetBlockEnabled("blkSumStats", false)
    AP:OpenUI("summary")
    local sumP = apFrame.tabPanels.summary
    assert(sumP._c1:IsShown() and not sumP._c2:IsShown() and not sumP._c3:IsShown() and not sumP._c4:IsShown(),
        "Summary tab must hide disabled cards!")
    assert(sumP._c1:GetWidth() == 744, "Single visible Summary card must stretch to 744px! got=" .. tostring(sumP._c1:GetWidth()))

    -- Presets & completion of onboarding
    wfAP.presetMinBtn._scripts.OnClick(wfAP.presetMinBtn, "LeftButton")
    assert(not AP:IsBlockEnabled("blkTabSummary") and not AP:IsBlockEnabled("blkTabBags") and not AP:IsBlockEnabled("blkTabServer"),
        "Minimal preset must disable optional tabs!")
    wfAP.applyBtn._scripts.OnClick(wfAP.applyBtn, "LeftButton")
    assert(not wfAP:IsShown() and AP:GetSetting("uiOnboardingDone") == true,
        "Apply must close AP_OnboardingFrame and persist uiOnboardingDone!")
    -- Re-opening main UI no longer auto-opens wizard, while /ap blocks does
    AP:OpenUI("top")
    assert(not wfAP:IsShown(), "Wizard must not auto-open once uiOnboardingDone == true!")
    SlashCmdList["ATTUNEPARSER"]("blocks")
    assert(wfAP:IsShown(), "/ap blocks must reopen AP_OnboardingFrame on demand!")
    wfAP.presetFullBtn._scripts.OnClick(wfAP.presetFullBtn, "LeftButton")
    wfAP.applyBtn._scripts.OnClick(wfAP.applyBtn, "LeftButton")
    assert(AP:IsBlockEnabled("blkTabSummary") and AP:IsBlockEnabled("blkTabSets") and AP:GetSetting("showValdrisBar") == true,
        "Full preset must re-enable all UI blocks & Valdris bar!")
    AP:OpenUI("server")
    AP:SetBlockEnabled("blkSrvAuto", false)
    assert(apFrame.tabPanels.server:GetWidth() > 0, "Server panel must stay active when right column enabled!")
    ''')
    run_suite_21de(lua3)
    print("STANDALONE AP INTEGRATIONS: PASSED")


def run_real_full_integrated_tests():
    lua4 = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua4.execute(WOW_SHIM)
    lua4.execute(r'''
    _G.ResourceBank = { usedEntries = 0, maxEntries = 120, contents = {} }
    _G.PRIME_ItemBank = { items = {}, byGuid = {}, cap = 100 }
    ''')
    for rel in [
        *ap_toc_rels(),
        *ttp_toc_rels(),
    ]:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua4.execute(fh.read())
    res4 = lua4.execute(r'''
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("ADDON_LOADED", "TalorianTP")
    _G._FireEvent("PLAYER_LOGIN")
    local function tick4()
        for _, fr in ipairs(_G._FRAMES) do
            if fr and fr:IsShown() and fr._scripts and fr._scripts.OnUpdate then fr._scripts.OnUpdate(fr, 0.05) end
        end
    end
    local ui = TalorianTP:OpenUI(1)
    tick4()
    ui:Raise()
    AttuneParser:OpenUI("top")
    tick4()
    assert(_G.AttuneParserFrame and (_G.AttuneParserFrame._raisedAt or 0) > (ui._raisedAt or 0),
        "Full integrated: AttuneParserFrame must raise above TalorianMainFrame!")
    AttuneParser:OpenTalorianUI()
    tick4()
    assert((ui._raisedAt or 0) > (_G.AttuneParserFrame._raisedAt or 0),
        "Full integrated: OpenTalorianUI must raise TalorianMainFrame above AttuneParserFrame!")
    TalorianTP_ToggleAnalysisWindow()
    tick4()
    local af = _G.TalorianAnalysisFrame
    assert(af and af:IsShown() and (af._raisedAt or 0) > (ui._raisedAt or 0),
        "Full integrated: TalorianAnalysisFrame must raise above TalorianMainFrame!")
    local allBtn
    for _, sb in ipairs(af.statusBtns or {}) do if sb.id == "all" then allBtn = sb end end
    assert(allBtn, "Expected 'all' filter button")
    allBtn._scripts.OnClick(allBtn)
    assert(af.itemRows[1] and af.itemRows[1]:IsShown() and af.itemRows[1].itemData and (af.itemRows[1].itemData.coreStats or 0) >= 0,
        "Full integrated: Explorer must populate real AttuneParser ZoneItems for ICC!")
    af.itemRows[1]._scripts.OnEnter(af.itemRows[1])

    -- Suite 21k Integrated & TalorianTP audit regressions:
    -- 1. Frame stratas match HIGH across both addons
    assert(ui:GetFrameStrata() == "HIGH", "TalorianMainFrame must use HIGH strata!")
    assert(af:GetFrameStrata() == "HIGH", "TalorianAnalysisFrame must use HIGH strata!")
    assert(_G.AttuneParserFrame:GetFrameStrata() == "HIGH", "AttuneParserFrame must use HIGH strata!")
    -- 2. SelectDestInTalorianUI & FindDestByZoneOrName preserve UBRS by name on shared zoneId 1583
    assert(TalorianTP_SelectZone(1583, "Верхняя часть пика Черной горы") == true)
    assert(TalorianTP_DB.targetRaid == "Верхняя часть пика Черной горы" and TalorianTP_DB.dungeonEra == "Classic",
        "UBRS selection on zoneId 1583 must pick UBRS & Classic! got=" .. tostring(TalorianTP_DB.targetRaid))
    -- 3. Dungeon filter in Explorer hides 3/4 diff buttons & clamps diff > 2
    local dngBtn, d3Btn
    for _, b in ipairs(af.kindBtns or {}) do if b.id == "dungeon" then dngBtn = b end end
    for _, b in ipairs(af.diffBtns or {}) do if b.id == 3 then d3Btn = b end end
    assert(dngBtn and d3Btn)
    d3Btn._scripts.OnClick(d3Btn)
    dngBtn._scripts.OnClick(dngBtn)
    assert(not d3Btn:IsShown(), "10H/25H diff buttons must hide in Explorer Dungeon mode!")
    -- 4. ResolveWorldBossName strips |count|flags from AP.Data.Creatures
    AttuneParser.Data.Creatures[999111] = "ТестБосс|12|0"
    assert(AttuneParser:GetWorldBossName(999111) == "ТестБосс", "Creature name must strip |count|flags!")
    AttuneParser.Data.Creatures[999111] = nil
    -- 5. GetValdrisPickerItems -> EvalItemForValdris handles attun == false as no_attune
    local _oCAIS2, _oGCS2, _oGCL2, _oGII2 = _G.CustomAttuneItemStatus, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetItemInfo
    _G.GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end
    _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "|cffa335ee|Hitem:999222:0:0:0:0:0:0:0:80|h[НепоглТест]|h|r" or nil end
    _G.GetItemInfo = function(x)
        if tostring(x):find("999222", 1, true) then
            return "НепоглТест", "|cffa335ee|Hitem:999222:0:0:0:0:0:0:0:80|h[НепоглТест]|h|r", 4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "Interface\\Icons\\INV_Misc_QuestionMark"
        end
        return _oGII2(x)
    end
    _G.CustomAttuneItemStatus = function(eid)
        if eid == 999222 then return false, false, 0, false end
        return _oCAIS2 and _oCAIS2(eid) or false, false, 0, true
    end
    local pItems = AttuneParser:GetValdrisPickerItems("bags")
    _G.CustomAttuneItemStatus, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetItemInfo = _oCAIS2, _oGCS2, _oGCL2, _oGII2
    assert(pItems and pItems[1] and pItems[1].statusKey == "no_attune",
        "Valdris picker must classify attun==false as no_attune! got=" .. tostring(pItems and pItems[1] and pItems[1].statusKey))
    -- 6. TalorianTP_DeleteAllTalorianMacros combat guard & account+char cleanup
    local _oICL, _oGNM, _oGMI, _oDM = _G.InCombatLockdown, _G.GetNumMacros, _G.GetMacroInfo, _G.DeleteMacro
    _G.InCombatLockdown = function() return true end
    local deletedC = TalorianTP_DeleteAllTalorianMacros()
    assert(deletedC == 0, "DeleteAllTalorianMacros must abort cleanly in combat!")
    _G.InCombatLockdown = function() return false end
    local mockMacros = { [1] = "T_ЦЛК", [37] = "T_БВЛ", [38] = "MyCustom" }
    local deletedIds = {}
    _G.GetNumMacros = function() return 2, 2 end
    _G.GetMacroInfo = function(idx) return mockMacros[idx] end
    _G.DeleteMacro = function(idx) table.insert(deletedIds, idx) end
    local deletedAll = TalorianTP_DeleteAllTalorianMacros()
    _G.InCombatLockdown, _G.GetNumMacros, _G.GetMacroInfo, _G.DeleteMacro = _oICL, _oGNM, _oGMI, _oDM
    assert(deletedAll == 2 and #deletedIds == 2, "DeleteAllTalorianMacros must clean both general and char T_* macros! got=" .. tostring(deletedAll))

    -- Suite 21l: Interactive mouse scrollbars in TalorianTP Explorer, TalorianTopFrame, and AP_ValdrisPickerFrame
    assert(af.zoneScroll and af.zoneScroll._bar and af.zoneScroll._thumb and af.zoneScroll._up and af.zoneScroll._dn,
        "Explorer zoneScroll must use PS.AttachScroll interactive controls!")
    assert(af.itemScroll and af.itemScroll._bar and af.itemScroll._thumb and af.itemScroll._up and af.itemScroll._dn,
        "Explorer itemScroll must use PS.AttachScroll interactive controls!")
    assert(af.zoneScroll._bar:IsShown(), "Explorer zoneScroll bar must show when raids > VIS_ZONES!")
    local zFirst0 = af.zoneRows[1] and af.zoneRows[1].zoneRec and af.zoneRows[1].zoneRec.dest and af.zoneRows[1].zoneRec.dest.name
    af.zoneScroll._dn._scripts.OnMouseDown(af.zoneScroll._dn, "LeftButton")
    af.zoneScroll._dn._scripts.OnMouseUp(af.zoneScroll._dn, "LeftButton")
    af.zoneScroll._dn._scripts.OnClick(af.zoneScroll._dn, "LeftButton")
    local zOffAfterDn = af.zoneScroll.offset
    local zFirst1 = af.zoneRows[1] and af.zoneRows[1].zoneRec and af.zoneRows[1].zoneRec.dest and af.zoneRows[1].zoneRec.dest.name
    assert(zOffAfterDn > 0 and zFirst1 ~= zFirst0, "Explorer zoneScroll down button must shift zone rows! got off=" .. tostring(zOffAfterDn))
    af.zoneScroll._up._scripts.OnClick(af.zoneScroll._up, "LeftButton")
    assert(af.zoneScroll.offset == 0, "Explorer zoneScroll up button must return to 0! got=" .. tostring(af.zoneScroll.offset))

    -- Dragging itemScroll thumb in Explorer
    assert(af.itemScroll._bar:IsShown() and (af.itemScroll.total or 0) > 10, "ICC 'all' status must fill > 10 items for scrollbar test!")
    local iFirst0 = af.itemRows[1] and af.itemRows[1].itemData and af.itemRows[1].itemData.id
    local _oGCP2, cy2 = _G.GetCursorPosition, 300
    _G.GetCursorPosition = function() return 600, cy2 end
    af.itemScroll._thumb._scripts.OnMouseDown(af.itemScroll._thumb, "LeftButton")
    cy2 = 120
    _G._TickAll(0.05)
    local iOffDrag = af.itemScroll.offset
    local iFirst1 = af.itemRows[1] and af.itemRows[1].itemData and af.itemRows[1].itemData.id
    af.itemScroll._thumb._scripts.OnMouseUp(af.itemScroll._thumb, "LeftButton")
    assert(iOffDrag > 0 and iFirst1 ~= iFirst0, "Dragging Explorer itemScroll thumb must scroll items! got off=" .. tostring(iOffDrag))
    cy2 = 120
    af.itemScroll._thumb._scripts.OnMouseDown(af.itemScroll._thumb, "LeftButton")
    cy2 = 290
    _G._TickAll(0.05)
    af.itemScroll._thumb._scripts.OnMouseUp(af.itemScroll._thumb, "LeftButton")
    assert(af.itemScroll.offset < iOffDrag, "Dragging thumb upward must scroll back up! got=" .. tostring(af.itemScroll.offset))

    -- TalorianTopFrame scrollFrame buttons, drag & wheel
    TalorianTP_ToggleTopWindow()
    tick4()
    local tf = _G.TalorianTopFrame
    assert(tf and tf:IsShown() and tf.scrollFrame and tf.scrollFrame._bar and tf.scrollFrame._bar:IsShown(),
        "TalorianTopFrame must display interactive scrollbar when rows > 14!")
    tf.scrollFrame._dn._scripts.OnClick(tf.scrollFrame._dn, "LeftButton")
    assert(tf.scrollFrame.offset > 0, "TalorianTopFrame dn button must scroll! got=" .. tostring(tf.scrollFrame.offset))
    tf.scrollFrame._up._scripts.OnClick(tf.scrollFrame._up, "LeftButton")
    assert(tf.scrollFrame.offset == 0, "TalorianTopFrame up button must return to 0! got=" .. tostring(tf.scrollFrame.offset))
    cy2 = 300
    tf.scrollFrame._thumb._scripts.OnMouseDown(tf.scrollFrame._thumb, "LeftButton")
    cy2 = 100
    _G._TickAll(0.05)
    tf.scrollFrame._thumb._scripts.OnMouseUp(tf.scrollFrame._thumb, "LeftButton")
    assert(tf.scrollFrame.offset > 0, "TalorianTopFrame thumb drag must scroll! got=" .. tostring(tf.scrollFrame.offset))
    local sb = tf.scrollFrame._parent
    sb._scripts.OnMouseWheel(sb, 1)
    assert(tf.scrollFrame.offset >= 0, "TalorianTopFrame scrollBox OnMouseWheel must execute cleanly!")
    af.zoneScroll:_ScrollTo(0)
    af.zoneScroll._parent._scripts.OnMouseWheel(af.zoneScroll._parent, -1)
    assert(af.zoneScroll.offset == 2, "Explorer leftBox wheel downward must step +2! got=" .. tostring(af.zoneScroll.offset))

    -- AP_ValdrisPickerFrame interactive scrollbar when > 8 items exist
    local _oGII3, _oGCS3, _oGCL3 = _G.GetItemInfo, _G.GetContainerNumSlots, _G.GetContainerItemLink
    _G.GetContainerNumSlots = function(b) return b == 0 and 12 or 0 end
    _G.GetContainerItemLink = function(b, s)
        if b == 0 and s >= 1 and s <= 12 then
            return "|cffa335ee|Hitem:" .. (999300 + s) .. ":0:0:0:0:0:0:0:80|h[ВальдрисТест" .. s .. "]|h|r"
        end
        return nil
    end
    _G.GetItemInfo = function(x)
        local sid = tostring(x):match("9993(%d%d)")
        if sid then
            local id = 999300 + tonumber(sid)
            return "ВальдрисТест" .. sid, "|cffa335ee|Hitem:" .. id .. ":0:0:0:0:0:0:0:80|h[ВальдрисТест" .. sid .. "]|h|r",
                4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "Interface\\Icons\\INV_Misc_QuestionMark"
        end
        return _oGII3(x)
    end
    local _ipf4 = _G.ItemProgressFrame or CreateFrame("Frame", "ItemProgressFrame")
    _ipf4:Show()
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_OPEN", "1", "WHISPER", "TestHero")
    if _G.AP_ValdrisAutoBar and _G.AP_ValdrisAutoBar.pickBtn then
        _G.AP_ValdrisAutoBar.pickBtn._scripts.OnClick(_G.AP_ValdrisAutoBar.pickBtn, "LeftButton")
    end
    local vpf = _G.AP_ValdrisPickerFrame
    assert(vpf and vpf.sf and vpf.sf._bar and vpf.sf._bar:IsShown(), "Valdris picker scrollbar must show with 12 items!")
    vpf.sf._dn._scripts.OnClick(vpf.sf._dn, "LeftButton")
    assert(vpf.offset > 0, "Valdris picker down button must advance offset! got=" .. tostring(vpf.offset))
    cy2 = 240
    vpf.sf._thumb._scripts.OnMouseDown(vpf.sf._thumb, "LeftButton")
    cy2 = 120
    _G._TickAll(0.05)
    vpf.sf._thumb._scripts.OnMouseUp(vpf.sf._thumb, "LeftButton")
    assert(vpf.offset >= 2, "Valdris picker thumb drag must scroll! got=" .. tostring(vpf.offset))
    _G.GetCursorPosition = _oGCP2
    _G.GetItemInfo, _G.GetContainerNumSlots, _G.GetContainerItemLink = _oGII3, _oGCS3, _oGCL3

    -- Suite 21m: Target highlight (QNCWrapper) + 3D HUD (QNP/QNW) freeze/overflow hardening
    local ui5 = TalorianTP:OpenUI(5)
    assert(ui5 and ui5.serverPanel, "Tab 5 serverPanel must exist!")
    TalorianTP_DB.serverCtrl.hudEnabled = false
    TalorianTP_DB.serverCtrl.qncEnabled = false
    TalorianTP.serverCtrl:UpdateHUDVisibility()
    TalorianTP.serverCtrl:RefreshQNCHighlight()
    -- Find HUD and QNC toggle buttons on Tab 5 column 3 and click both cleanly
    local hudBtn, qncBtn
    for _, fr in ipairs(_G._FRAMES) do
        local txt = fr.txt and fr.txt.GetText and fr.txt:GetText()
        if type(txt) == "string" then
            if txt:find("Стрелка к цели:", 1, true) then hudBtn = fr end
            if txt:find("Подсветка цели:", 1, true) then qncBtn = fr end
        end
    end
    assert(hudBtn and qncBtn, "Tab 5 must expose hudToggleBtn and qncToggleBtn!")
    -- Verify CountBits handles non-finite PrimePepe.sel during Tab 5 Refresh
    _G.PrimePepe = { cur = 1, mask = 1, sel = 1.0/0.0, slots = 1 }
    ui5.serverPanel:Refresh()
    _G.PrimePepe = nil
    hudBtn._scripts.OnClick(hudBtn, "LeftButton")
    qncBtn._scripts.OnClick(qncBtn, "LeftButton")
    assert(TalorianTP_DB.serverCtrl.hudEnabled == true and TalorianTP_DB.serverCtrl.qncEnabled == true,
        "Clicking HUD + QNC buttons must enable both toggles!")
    assert(hudBtn.txt:GetText():find("ВКЛ", 1, true) and qncBtn.txt:GetText():find("ВКЛ", 1, true),
        "Both buttons must display ВКЛ after enabling!")

    -- 1. QNCWrapper preserves exact arg count (no trailing nil) and multi-returns
    local _prevMac = _G.IsMacClient
    local _origArgCounts = {}
    local _lastMergedQNC = nil
    local _multiProbe
    _multiProbe = function(key, ...)
        _origArgCounts[key] = select("#", ...)
        if key == "QNC" then
            _lastMergedQNC = select(1, ...)
            return 1
        elseif key == "PVQ" then
            return 1, 2, 3, 4, 5, 6, 7, 8
        elseif key == "QNP" then
            return 100.0, 200.0, 50.0, 1e18
        elseif key == "QNW" then
            return 0.0/0.0, 0.5, 1.0, 1
        end
        return 5
    end
    local scObj = TalorianTP.serverCtrl
    _G.IsMacClient = function(key, ...)
        return _multiProbe(key, ...)
    end
    scObj:EnsureQNCWrapper()
    local r1, r2, r3, r4, r5, r6, r7, r8 = _G.IsMacClient("PVQ")
    assert(_origArgCounts["PVQ"] == 0, "1-arg IsMacClient('PVQ') must forward 0 extra args, got=" .. tostring(_origArgCounts["PVQ"]))
    assert(r1 == 1 and r8 == 8, "QNCWrapper must pass through all 8 return values!")

    -- 2. Extreme/huge/NaN facing & QNW NaN must never hang UpdateHUDTick or crash SetPoint
    tick4()
    local origProbe = _multiProbe
    _multiProbe = function(key, ...)
        if key == "QNP" and select("#", ...) > 0 then
            return 0.0/0.0, 1.0/0.0, 0.0
        elseif key == "QNP" then
            return 100.0, 200.0, 50.0, 1.0/0.0
        end
        return origProbe(key, ...)
    end
    scObj:UpdateHUDTick()

    -- 3. 12-entry MergeQNC priority + deduplication + zero-GUID filtering + self-call safety
    local ext12 = {}
    for k = 1, 12 do ext12[k] = string.format("0xCAD000000000%04d:1,0,0", k) end
    _G._TARGET_GUID = "0xF130001234000001"
    _G._FOCUS_GUID = "0xF130005678000002"
    scObj:RefreshQNCHighlight()
    _G.IsMacClient("QNC", table.concat(ext12, ";"))
    assert(type(_lastMergedQNC) == "string", "QNC wrapper must invoke underlying QNC!")
    local qParts = { strsplit(";", _lastMergedQNC) }
    assert(#qParts <= 12, "Merged QNC count must not exceed 12! got=" .. #qParts)
    assert(_lastMergedQNC:find("0xF130001234000001", 1, true) and _lastMergedQNC:find("0xF130005678000002", 1, true),
        "Merged QNC must prioritize target and focus GUIDs ahead of 12 external entries!")
    _G._TARGET_GUID = "0x0000000000000000"
    _G._FOCUS_EXISTS = false
    scObj:RefreshQNCHighlight()
    assert(not _lastMergedQNC:find("0x0000000000000000", 1, true), "All-zero GUID must be ignored in QNC!")

    -- 4. Guard EnsureQNCWrapper against re-wrapping QNCWrapper itself
    local _qncWrapRef = _G.IsMacClient
    assert(scObj:EnsureQNCWrapper() == true and _G.IsMacClient == _qncWrapRef, "EnsureQNCWrapper must remain idempotent!")

    -- Restore _prevMac and disable toggles cleanly
    _G._TARGET_GUID = "0xF130001234000001"
    _G._FOCUS_EXISTS = true
    _G.IsMacClient = _prevMac
    scObj:EnsureQNCWrapper()
    qncBtn._scripts.OnClick(qncBtn, "LeftButton")
    hudBtn._scripts.OnClick(hudBtn, "LeftButton")
    assert(not TalorianTP_DB.serverCtrl.qncEnabled and not TalorianTP_DB.serverCtrl.hudEnabled)

    -- Suite 22b (TalorianTP): Modular UI blocks, dynamic reflow, cardProgress toggle & first-run wizard
    assert(_G.TalorianOnboardingFrame and _G.TalorianOnboardingFrame:IsShown(),
        "First-run TalorianTP:OpenUI on fresh DB must show TalorianOnboardingFrame!")
    local wfT = _G.TalorianOnboardingFrame
    assert(wfT.rows and wfT.rows[1] and wfT.rows[1]:IsShown(), "Talorian onboarding wizard must populate rows!")
    -- Toggle individual blocks & verify layout reflows cleanly
    TalorianTP:SetBlockEnabled("modeBar", false)
    TalorianTP:SetBlockEnabled("bottomTools", false)
    TalorianTP:SetBlockEnabled("tabServer", false)
    local ui22 = TalorianTP:OpenUI(5)
    assert(not ui22.modeBar:IsShown(), "modeBar must hide when disabled!")
    assert(not ui22.statusBar:IsShown(), "statusBar must hide when bottomTools == false!")
    assert(not ui22.tabs[5]:IsShown(), "Tab 5 button must hide when tabServer == false!")
    assert(TalorianTP_DB.activeTab == 1, "Hiding Tab 5 while selected must fall back to Tab 1! got=" .. tostring(TalorianTP_DB.activeTab))
    -- Toggle cardProgress off: hides progress bars & badges on destButtons
    TalorianTP:SetBlockEnabled("cardProgress", false)
    ui22:RefreshButtons()
    assert(ui22.destButtons[1] and not ui22.destButtons[1].progBg:IsShown(), "progBg must hide when cardProgress == false!")
    assert(ui22.destButtons[1].badge:GetText() == "", "card badge must clear when cardProgress == false!")
    -- Presets + Apply persists uiOnboardingDone
    wfT.presetMinBtn._scripts.OnClick(wfT.presetMinBtn, "LeftButton")
    assert(not TalorianTP:IsBlockEnabled("headerUtils") and not ui22.resetBtn:IsShown(), "Minimal preset must hide headerUtils!")
    wfT.applyBtn._scripts.OnClick(wfT.applyBtn, "LeftButton")
    assert(not wfT:IsShown() and TalorianTP_DB.uiOnboardingDone == true, "Apply must close TalorianOnboardingFrame and set uiOnboardingDone!")
    -- /ttp blocks reopens wizard on demand
    SlashCmdList["TALORIANTP"]("blocks")
    assert(wfT:IsShown(), "/ttp blocks must reopen TalorianOnboardingFrame!")
    wfT.presetFullBtn._scripts.OnClick(wfT.presetFullBtn, "LeftButton")
    wfT.applyBtn._scripts.OnClick(wfT.applyBtn, "LeftButton")
    assert(TalorianTP:IsBlockEnabled("modeBar") and TalorianTP:IsBlockEnabled("tabServer") and ui22.tabs[5]:IsShown(),
        "Full preset must restore all TalorianTP UI blocks!")
    -- Verify difficulty tier labels ("1: Необычная") and tooltips exist in server tab
    ui22.tabs[5]._scripts.OnClick(ui22.tabs[5], "LeftButton")
    local foundNeob = false
    for _, fr in ipairs(_G._FRAMES) do
        if fr.txt and fr.txt:GetText() == "1: Необычная" then
            foundNeob = true
            assert(fr._scripts and fr._scripts.OnEnter, "1: Необычная must have OnEnter tooltip!")
        end
    end
    assert(foundNeob, "TalorianTP server tab must label tier 1 as '1: Необычная'!")

    -- Suite 23: Comprehensive regression tests for AttuneParser v1.3.4 + TalorianTP v4.3.2 bugfixes
    local AP = AttuneParser
    -- 1. AP:InvalidateCaches(false) clears AP._mem.itemMetaCache & sourceCache in-place
    AP.Data.Items[99601] = "4|1|6|4|200|80|100|1|0|0|-1|0|5:10|OldItem"
    local rOld = AP.ParseItemRecord(99601)
    assert(rOld.coreSum == 10 and AP._mem.itemMetaCache[99601] == rOld)
    AP.Data.Items[99601] = "4|1|6|4|200|80|100|1|0|0|-1|0|5:55|NewItem"
    AP:InvalidateCaches(false)
    assert(AP._mem.itemMetaCache[99601] == nil and AP.ParseItemRecord(99601).coreSum == 55,
        "InvalidateCaches(false) must clear AP._mem.itemMetaCache in place!")
    AP.Data.Items[99601] = nil; AP:InvalidateCaches(false)

    -- 2. AP:GetItemStats(eid, numericSfx) uses AttuneParserDB.seenSuffixes without fullLink
    AttuneParserDB.seenSuffixes[99602] = { [77] = { stats = { [5] = 33 }, coreSum = 33, armor = 12, hp = 0 } }
    local _, sCs = AP:GetItemStats(99602, 77)
    assert(sCs == 33, "GetItemStats with numeric suffix 77 must return cached coreSum=33! got=" .. tostring(sCs))
    AttuneParserDB.seenSuffixes[99602] = nil

    -- 3. AP:GetItemDiffTag clamps bit 4 -> 1 on 2-difficulty WotLK raid (3456 Naxx)
    local dTag2 = AP:GetItemDiffTag(40384, 3456, 4, false)
    assert(dTag2 ~= "", "GetItemDiffTag(3456, mask=4) must clamp heroic bit to 2-diff label instead of ''! got=" .. tostring(dTag2))

    -- 4. ASMSG_AS_BL accepts wildcard tier -1
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AS_BL", "99603:-1", "WHISPER", "TestHero")
    assert(AP:IsItemBlacklisted(99603, 2) == true, "ASMSG_AS_BL must accept -1 wildcard tier!")

    -- 5. IB_RES does not confirm a disenchant, IB_DEL precedes callbacks.
    AP.serverSync.ibSplit.inFlightKind = "splitn"
    AP.serverSync.ibSplit.inFlightAt = _G._TIME
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tsplitn", "WHISPER", "TestHero")
    assert(AP.serverSync.ibSplit.inFlightKind == "splitn", "IB_RES cannot complete a pending batch")
    AP.serverSync.ibSplit.expected, AP.serverSync.ibSplit.removed = {[99610]=true}, 0
    AP.serverSync.ibSplit.inFlightCount = 1

    _G.PRIME_ItemBank.items = { { guid = 99610, entry = 63021, suffix = 0, forge = 0, link = "item:63021:0:0:0:0:0:0" } }
    _G.PRIME_ItemBank.byGuid = { [99610] = _G.PRIME_ItemBank.items[1] }
    AP.serverSync.ib.items = _G.PRIME_ItemBank.items
    AP.serverSync.ib.byGuid = _G.PRIME_ItemBank.byGuid
    local sawRemovedOnEvent = false
    AP:RegisterCallback("SERVER_SYNC_UPDATED", function(_, tag)
        if tag == "ASMSG_IB_DEL" then sawRemovedOnEvent = (#AP.serverSync.ib.items == 0) end
    end)
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DEL", "99610", "WHISPER", "TestHero")
    assert(sawRemovedOnEvent, "ASMSG_IB_DEL must remove item from SS.ib.items BEFORE firing SERVER_SYNC_UPDATED!")

    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_DSP_MASS", "1\t1\t\t413050:1\t0\t270", "WHISPER", "TestHero")
    assert(AP.serverSync.ibSplit.inFlightKind == nil, "DSP_MASS must complete the batch")
    -- 6. TalorianTP QNCWrapper self-heals and does not re-wrap external hook over QNCWrapper
    local sc23 = TalorianTP.serverCtrl
    local _oMac23 = _G.IsMacClient
    sc23:EnsureQNCWrapper()
    local qWrap23 = _G.IsMacClient
    local extCalls = 0
    local function ExtWrapper(k, ...)
        extCalls = extCalls + 1
        return qWrap23(k, ...)
    end
    _G.IsMacClient = ExtWrapper
    sc23:EnsureQNCWrapper()
    local okExt = pcall(_G.IsMacClient, "QNC", "")
    assert(okExt and extCalls == 1 and _G.IsMacClient == ExtWrapper,
        "QNCWrapper must break self-cycle with external wrapper and restore chain! extCalls=" .. tostring(extCalls))
    sc23:EnsureQNCWrapper()
    assert(_G.IsMacClient == ExtWrapper, "EnsureQNCWrapper must keep known external wrapper intact!")
    local okExt2 = pcall(_G.IsMacClient, "QNC", "")
    assert(okExt2 and extCalls == 2, "Subsequent calls must continue cleanly through ExtWrapper! extCalls=" .. tostring(extCalls))
    _G.IsMacClient = _oMac23

    -- 7. TalorianTP MERCHANT_SHOW double-vendor guard + auctionTrade block hide
    sc23.pepe.mask = 7; sc23.pepe.slots = 2; sc23.pepe.sel = 5; sc23.pepe.cur = 1
    TalorianTP_DB.serverCtrl.autoPepeMerchant = true
    _G._FireEvent("MERCHANT_SHOW")
    local origSaved = sc23.pepe.lastMerchSwap
    sc23.pepe.sel = 2
    _G._FireEvent("MERCHANT_SHOW") -- back-to-back vendor without close!
    assert(sc23.pepe.lastMerchSwap == origSaved and origSaved == 5,
        "Back-to-back MERCHANT_SHOW must preserve initial lastMerchSwap! got=" .. tostring(sc23.pepe.lastMerchSwap))
    _G._FireEvent("MERCHANT_CLOSED")
    assert(sc23.pepe.lastMerchSwap == 5, "Sending alone must not clear the merchant restore")
    for i=1,16 do _G._TickAll(0.1) end
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PEPE_STATE", "1 7 5 3", "WHISPER", "TestHero")
    assert(sc23.pepe.lastMerchSwap == nil and sc23.pepe.sel == 5, "MERCHANT_CLOSED must restore sel=5! got=" .. tostring(sc23.pepe.sel))

    TalorianTP:SetBlockEnabled("auctionTrade", false)
    _G.AuctionFrame = _G.AuctionFrame or CreateFrame("Frame", "AuctionFrame")
    _G.AuctionFrame:Show()
    if TalorianTP_RefreshAuctionHelper then TalorianTP_RefreshAuctionHelper() end
    assert((not _G.TalorianAuctionButton or not _G.TalorianAuctionButton:IsShown())
        and (not _G.TalorianAuctionFrame or not _G.TalorianAuctionFrame:IsShown()),
        "Disabling auctionTrade block must hide both TalorianAuctionFrame and TalorianAuctionButton!")
    TalorianTP:SetBlockEnabled("auctionTrade", true)
    _G.AuctionFrame:Hide()

    -- Suite 24: 2026-12-01 Client Repack & Protocol Audit Regressions (AP v1.3.5 + TalorianTP v4.3.3)
    -- 24.1: ASMSG_FORGE_MAP maps E:39..66 into main bank container bag=-1 slots 1..28
    _G.BankFrame = _G.BankFrame or CreateFrame("Frame", "BankFrame")
    _G.BankFrame:Show()
    local _origGCS24, _origGCIL24 = _G.GetContainerNumSlots, _G.GetContainerItemLink
    local _oCAS24, _oCAP24, _oCAAT24 = _G.CustomAttuneItemStatus, _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier
    AP.Data.Items[99611] = "4|4|6|4|251|80|100|1|0|0|-1|0|5:25|BankTestItem"
    AP:InvalidateCaches(false)
    _G.CustomAttuneProgress = function(id, sfx)
        if id == 99611 then return 0, nil, 0, 0 end
        if _oCAP24 then return _oCAP24(id, sfx) end
        return -1, nil, 0, 0
    end
    _G.CustomAttuneAbsorbedTier = function(id, sfx)
        if id == 99611 then return 0 end
        if _oCAAT24 then return _oCAAT24(id, sfx) end
        return nil
    end
    local _bag24 = { [-1] = { [1] = "item:99611:0:0:0:0:0:0" } }
    _G.GetContainerNumSlots = function(b)
        if b == -1 then return 28 end
        return _origGCS24 and _origGCS24(b) or 0
    end
    _G.GetContainerItemLink = function(b, s)
        if b == -1 then return _bag24[-1][s] end
        return _origGCIL24 and _origGCIL24(b, s) or nil
    end
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_FORGE_MAP", "E:39:2", "UNKNOWN", UnitName("player"))
    assert(AP.forgeBag[-1] and AP.forgeBag[-1][1] == 2,
        "24.1: ASMSG_FORGE_MAP E:39:2 must map to AP.forgeBag[-1][1]=2! got=" .. tostring(AP.forgeBag[-1] and AP.forgeBag[-1][1]))
    local stBank24 = AP:GetBagItemsStatus(true)
    local foundBank24 = false
    for _, it in ipairs(stBank24.readyToAbsorb or {}) do
        if it.where == "bank" and it.bag == -1 and it.slot == 1 and it.itemId == 99611 and it.instanceTier == 2 then
            foundBank24 = true
            break
        end
    end
    assert(foundBank24, "24.1: GetBagItemsStatus must resolve instanceTier=2 for main bank bag=-1 slot=1 from E:39:2!")
    _G.BankFrame:Hide()
    AP.Data.Items[99611] = nil
    _G.CustomAttuneProgress = _oCAP24
    _G.CustomAttuneAbsorbedTier = _oCAAT24
    _G.GetContainerNumSlots = _origGCS24
    _G.GetContainerItemLink = _origGCIL24
    AP:InvalidateCaches(false)

    -- 24.2: ASMSG_PETLOOT_STATE supports PETSTOR_1129 tiers 0..5 and caps 100..1000
    local plFields = {}
    for i = 1, 29 do plFields[i] = "0" end
    plFields[7] = "5"; plFields[9] = "12"; plFields[10] = "1000"; plFields[20] = "10"; plFields[21] = "99"
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PETLOOT_STATE", table.concat(plFields, ":"), "WHISPER", UnitName("player"))
    assert(AP.petLootState.tier == 5 and AP.petLootState.cap == 1000,
        "24.2: ASMSG_PETLOOT_STATE must expose tier=5 and cap=1000!")
    plFields[7] = "4"; plFields[10] = "0"; plFields[21] = "100"
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PETLOOT_STATE", table.concat(plFields, ":"), "WHISPER", UnitName("player"))
    assert(AP.petLootState.tier == 4 and AP.petLootState.cap == 700,
        "24.2: ASMSG_PETLOOT_STATE tier 4 fallback cap must be 700! got=" .. tostring(AP.petLootState.cap))

    -- 24.3: EvalItemForValdris fallback preserves item suffix link when CustomAttuneItemStatus is nil
    local _oGCS24b, _oGCIL24b, _oGII24b = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetItemInfo
    local _origFB24 = AP.forgeBag
    AP.Data.Items[99612] = "4|4|5|4|251|80|100|1|2|0|-1|0|5:25|ValdrisSfxItem"
    _G.CustomAttuneItemStatus = nil
    _G.CustomAttuneProgress = function(id, sfx)
        if id == 99612 and sfx == 77 then return 0, nil, 0, 0 end
        return -1, nil, 0, 0
    end
    _G.CustomAttuneAbsorbedTier = nil
    AP:InvalidateCaches(false)
    local _sfxBag24 = { [0] = { [1] = "item:99612:0:0:0:0:0:77:0" } }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
    _G.GetContainerItemLink = function(b, s) return _sfxBag24[b] and _sfxBag24[b][s] end
    _G.GetItemInfo = function(x)
        if tostring(x):find("99612", 1, true) then
            return "ValdrisSfxItem", "item:99612:0:0:0:0:0:77:0", 4, 251, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "Interface\\Icons\\INV_Misc_QuestionMark"
        end
        return _oGII24b(x)
    end
    AP.forgeBag = { [0] = { [1] = 0 } }
    local candsSfx, totSfx = AP:GetValdrisCandidates(1)
    assert(totSfx == 1 and candsSfx[1] and candsSfx[1].eid == 99612 and candsSfx[1].sfx == 77,
        "24.3: EvalItemForValdris fallback must pass full suffixed link to GetItemServerStatus! got tot=" .. tostring(totSfx))
    AP.forgeBag = _origFB24
    AP.Data.Items[99612] = nil
    _G.GetContainerNumSlots = _oGCS24b
    _G.GetContainerItemLink = _oGCIL24b
    _G.GetItemInfo = _oGII24b
    _G.CustomAttuneItemStatus = _oCAS24
    _G.CustomAttuneProgress = _oCAP24
    _G.CustomAttuneAbsorbedTier = _oCAAT24
    AP:InvalidateCaches(false)

    -- 24.4: TalorianTP GOSSIP_SHOW never hijacks non-Talorian NPC and detects entry 500031 by GUID
    local _oUE24, _oUN24, _oUG24 = _G.UnitExists, _G.UnitName, _G.UnitGUID
    local _oGGO24, _oSGO24, _oDate24 = _G.GetGossipOptions, _G.SelectGossipOption, _G.date
    local _oMode24, _oEn24 = TalorianTP_DB.mode, TalorianTP_DB.enabled
    local _clicked24 = {}
    _G.date = _G.date or function() return "12:00:00" end
    _G.SelectGossipOption = function(idx) _clicked24[#_clicked24 + 1] = idx end
    _G.GetGossipOptions = function() return "Посмотреть банк", "gossip" end
    TalorianTP_DB.enabled = true
    TalorianTP_DB.mode = "bank"
    _G.UnitExists = function(u) return u == "npc" or u == "target" or u == "player" end
    _G.UnitName = function(u)
        if u == "npc" then return "Банкир Даларана" end
        if u == "target" then return "Талориан" end
        return _oUN24(u)
    end
    _G.UnitGUID = function(u)
        if u == "npc" then return "0xF130001234000001" end
        if u == "target" then return "0xF13007A13F000002" end
        return _oUG24(u)
    end
    _G._FireEvent("GOSSIP_SHOW")
    assert(#_clicked24 == 0, "24.4: GOSSIP_SHOW must NOT auto-select gossip on non-Talorian NPC even when targeting Talorian!")
    _G.UnitName = function(u)
        if u == "npc" then return "НовоеИмяСпутника" end
        return _oUN24(u)
    end
    _G.UnitGUID = function(u)
        if u == "npc" then return "0xF13007A13F000003" end -- entry 0x07A13F = 500031
        return _oUG24(u)
    end
    _G._FireEvent("GOSSIP_SHOW")
    assert(#_clicked24 == 1 and _clicked24[1] == 1,
        "24.4: GOSSIP_SHOW must trigger for Talorian NPC matched by entry 500031 GUID!")
    _G.UnitExists, _G.UnitName, _G.UnitGUID = _oUE24, _oUN24, _oUG24
    _G.GetGossipOptions, _G.SelectGossipOption, _G.date = _oGGO24, _oSGO24, _oDate24
    TalorianTP_DB.mode, TalorianTP_DB.enabled = _oMode24, _oEn24

    -- 24.5: TalorianTP + AttuneParser bridge ignores spoofed CHAT_MSG_ADDON ASMSG_ATC_ZONES
    local ui24 = TalorianTP:OpenUI()
    _G._TickAll(0.5)
    local _origRef24 = ui24.RefreshButtons
    local _refHits24 = 0
    ui24.RefreshButtons = function(self, ...)
        _refHits24 = _refHits24 + 1
        if _origRef24 then return _origRef24(self, ...) end
    end
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_ZONES", "1\t4812:0:99:Spoofed", "WHISPER", "EvilSpoofer")
    _G._TickAll(0.15)
    assert(_refHits24 == 0, "24.5: Main eventFrame must drop ASMSG_ATC_ZONES from other players! hits=" .. tostring(_refHits24))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_ZONES", "1\t4812:1:10:Цитадель Ледяной Короны", "WHISPER", UnitName("player"))
    _G._TickAll(0.15)
    assert(_refHits24 == 1, "24.5: Main eventFrame must accept own ASMSG_ATC_ZONES! hits=" .. tostring(_refHits24))
    ui24.RefreshButtons = _origRef24

    -- 24.6: SC:SetDungeonTier sends ACMSG_MPLUS_DLEVEL when MPlusV3.on and GetDungeonDifficulty() == 3
    local _oMP3_24, _oGDD_24 = _G.MPlusV3, _G.GetDungeonDifficulty
    _G.MPlusV3 = { on = true }
    _G.GetDungeonDifficulty = function() return 3 end
    _G._SENT_SRV = {}
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_DUNGEON_LEVEL_INFO_RESPONSE", "1", "WHISPER", "TestHero")
    sc23:SetDungeonTier(3)
    assert(#_G._SENT_SRV > 0 and _G._SENT_SRV[#_G._SENT_SRV].prefix == "ACMSG_MPLUS_DLEVEL" and _G._SENT_SRV[#_G._SENT_SRV].body == "3",
        "24.6: SetDungeonTier(3) in Mythic MPlusV3 must send ACMSG_MPLUS_DLEVEL!")
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_DUNGEON_LEVEL_INFO_RESPONSE", "3", "WHISPER", "TestHero")
    _G.GetDungeonDifficulty = function() return 1 end
    _G._SENT_ADDON = {}
    sc23:SetDungeonTier(2)
    assert(#_G._SENT_ADDON > 0 and _G._SENT_ADDON[#_G._SENT_ADDON].prefix == "ACMSG_DUNGEON_LEVEL_SET" and _G._SENT_ADDON[#_G._SENT_ADDON].body == "2",
        "24.6: SetDungeonTier(2) outside Mythic must send ACMSG_DUNGEON_LEVEL_SET!")
    _G.MPlusV3, _G.GetDungeonDifficulty = _oMP3_24, _oGDD_24

    -- 24.7: ASMSG_PRIMERET parses all 11 fields including near[0..3], knownTal, knownKl
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PRIMERET", "0\t4\t3\t2\t1\t1\t0\t1\t0\t1\t0", "WHISPER", UnitName("player"))
    assert(sc23.ret.near and sc23.ret.near[0] == true and sc23.ret.near[1] == false and sc23.ret.near[2] == true
        and sc23.ret.knownTal == true and sc23.ret.knownKl == false,
        "24.7: ASMSG_PRIMERET must parse near[0..3], knownTal, and knownKl!")

    -- 24.8: PrimePepe.PERK (singular P.PERK from custom_pepe.lua) resolves in Tab 5
    local _oPP24 = _G.PrimePepe
    local _oSel24 = sc23.pepe.sel
    _G.PrimePepe = { cur = 1, mask = 1, sel = 1, slots = 1, PERK = { [1] = "+5% Реп тест", [21] = "+50% Таверна тест" } }
    sc23.pepe.sel = 1
    ui24:SwitchTab(5)
    if ui24.serverPanel and ui24.serverPanel.Refresh then ui24.serverPanel:Refresh() end
    local sawPerkSing = false
    for _, rg in ipairs(_G._REGIONS or {}) do
        if type(rg._text) == "string" and rg._text:find("+5% Реп тест", 1, true) then
            sawPerkSing = true
            break
        end
    end
    assert(sawPerkSing, "24.8: ResolvePepePerkName must read PrimePepe.PERK (singular)!")
    _G.PrimePepe = _oPP24
    sc23.pepe.sel = _oSel24
    ui24:Hide()

    -- 24.9: QNCWrapper qncInCall does not nil out qncOrigMac when qncFallbackOrig is nil
    _G.IsMacClient = nil
    local innerCalls24 = 0
    local function SelfReenterInner(k, ...)
        innerCalls24 = innerCalls24 + 1
        if innerCalls24 == 1 then
            pcall(_G.IsMacClient, "QNC", "nested")
        end
        return "inner_ok"
    end
    _G.IsMacClient = SelfReenterInner
    sc23:EnsureQNCWrapper()
    local okR1, vR1 = pcall(_G.IsMacClient, "QNC", "")
    local okR2, vR2 = pcall(_G.IsMacClient, "QNC", "")
    assert(okR1 and vR1 == "inner_ok" and okR2 and vR2 == "inner_ok" and innerCalls24 == 2,
        "24.9: QNCWrapper re-entry with nil fallback must preserve inner handler! calls=" .. tostring(innerCalls24))
    _G.IsMacClient = _oMac23

    -- 25.x: WoW-Prime (PrimeHub) medallion chrome, minimap buttons, iconSmall registration & tooltip checks
    local PS_AP = AttuneParser.Skin
    local PS_TP = TalorianTP.Skin
    assert(PS_AP and PS_AP.CheckPrimeTex and PS_AP.PrimeTex and PS_AP.MakeMedallion and PS_AP.AttachBtnIcon and PS_AP.StyleCheck,
        "25.1: AttuneParser.Skin must expose WoW-Prime UI helpers!")
    assert(PS_TP and PS_TP.CheckPrimeTex and PS_TP.PrimeTex and PS_TP.MakeMedallion and PS_TP.AttachBtnIcon and PS_TP.StyleCheck,
        "25.1: TalorianTP.Skin must expose WoW-Prime UI helpers!")
    -- Standalone fallback check (without PrimeHub tex)
    assert(PS_AP.PrimeTex("hi_attune", "FALLBACK") == "FALLBACK", "25.1: Without PrimeHub textures, PrimeTex must return fallback!")
    assert(PS_TP.PrimeTex("hi_qnav", "FALLBACK_T") == "FALLBACK_T", "25.1: Without PrimeHub textures, Talorian PrimeTex must return fallback!")

    -- Simulated PrimeHub registration capture for both addons
    local _origPH25 = _G.PrimeHub
    local phRegs = {}
    _G.PrimeHub = {
        Register = function(_, def)
            phRegs[def.id] = def
        end,
    }
    AttuneParser._primeHubReg = nil
    _G._talorianPrimeHubReg = nil
    _G._FireEvent("ADDON_LOADED", "PrimeHub")
    assert(phRegs.attune_parser and phRegs.attune_parser.icon and phRegs.attune_parser.iconSmall,
        "25.2: AttuneParser must register PrimeHub tile with both icon and iconSmall!")
    assert(phRegs.talorian_tp and phRegs.talorian_tp.icon and phRegs.talorian_tp.iconSmall,
        "25.2: TalorianTP must register PrimeHub tile with both icon and iconSmall!")
    local apSt25 = phRegs.attune_parser.status()
    assert(type(apSt25) == "string" and (apSt25:find("Освоено", 1, true) or apSt25:find("Топ", 1, true)),
        "25.2: AttuneParser PrimeHub status must be readable Russian! got=" .. tostring(apSt25))
    TalorianTP_DB.enabled = true
    TalorianTP_DB.mode = "teleport"
    TalorianTP_DB.targetRaid = "Цитадель Ледяной Короны"
    local tpSt25 = phRegs.talorian_tp.status()
    assert(type(tpSt25) == "string" and tpSt25:find("ТП:", 1, true),
        "25.2: TalorianTP PrimeHub status must show active teleport target! got=" .. tostring(tpSt25))
    TalorianTP_DB.mode = "buffer"
    assert(phRegs.talorian_tp.status() == "Баффер", "25.2: TalorianTP PrimeHub status must show active mode Баффер!")
    TalorianTP_DB.enabled = false
    assert(phRegs.talorian_tp.status() == "Выключен", "25.2: TalorianTP PrimeHub status must show Выключен when disabled!")
    TalorianTP_DB.enabled = true
    TalorianTP_DB.mode = "teleport"

    -- Minimap buttons, emblems, and tooltips execute cleanly without errors
    local apMM = _G.AttuneParserMinimapButton
    local tpMM = _G.TalorianMinimapButton
    assert(apMM and apMM.badgeWrap and apMM.icon and apMM._scripts.OnEnter, "25.3: AttuneParserMinimapButton must have Prime badgeWrap & icon!")
    assert(tpMM and tpMM.icon and tpMM.UpdateVisualState and tpMM._scripts.OnEnter, "25.3: TalorianMinimapButton must have UpdateVisualState & icon!")
    assert(tpMM:GetParent() == Minimap and tpMM:GetFrameStrata() == Minimap:GetFrameStrata()
        and tpMM:GetFrameLevel() > Minimap:GetFrameLevel(),
        "25.3: Talorian minimap icon must stay above the map without covering the journal header")
    local okTT1 = pcall(apMM._scripts.OnEnter, apMM)
    local okTT2 = pcall(tpMM._scripts.OnEnter, tpMM)
    assert(okTT1 and okTT2, "25.3: Minimap button tooltips must render cleanly!")
    tpMM:UpdateVisualState()

    AttuneParser:OpenUI("top")
    assert(_G.AttuneParserFrame and _G.AttuneParserFrame.emblem, "25.4: AttuneParserFrame must attach WoW-Prime emblem!")
    _G.AttuneParserFrame:Hide()
    TalorianTP:OpenUI(1)
    assert(_G.TalorianMainFrame and _G.TalorianMainFrame.emblem, "25.4: TalorianMainFrame must attach WoW-Prime emblem!")
    _G.TalorianMainFrame:Hide()

    _G.PrimeHub = _origPH25

    return "FULL_INTEGRATED_PASSED"
    ''')
    print("FULL INTEGRATED RESULT:", res4)
    assert res4 == "FULL_INTEGRATED_PASSED"


def run_ui_overhaul_tests(include_talorian=True):
    """Suite 26: Verify item icons, softened borders, side tooltips, tab hints, PrimeHub icons, and Tab 5 tier colors."""
    lua_ui = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua_ui.execute(WOW_SHIM)
    lua_ui.execute(r'''
    _G._PH_REG = {}
    _G.PrimeHub = {
        Register = function(_, def)
            if type(def) == "table" and def.id then _G._PH_REG[def.id] = def end
        end,
        SetStatus = function(_, id, txt)
            _G._PH_REG[id] = _G._PH_REG[id] or {}
            _G._PH_REG[id]._st = txt
        end,
    }
    _G.EncounterJournal = CreateFrame("Frame", "EncounterJournal")
    _G.EncounterJournal.instanceID = 420
    _G.AuctionFrame = CreateFrame("Frame", "AuctionFrame")
    ''')
    files = [
        *ap_toc_rels(),
    ]
    if include_talorian:
        files.extend([
            *ttp_toc_rels(),
        ])
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua_ui.execute(fh.read())

    lua_ui.execute(r'''
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")
    AttuneParser.Data.Zones[999701] = { id = 999701, name = "ТестЗона26", exp = 3, isRaid = true }
    AttuneParser.Data.ZoneItems[999701] = { 99701 }
    AttuneParser.Data.Items[99701] = "4|4|5|4|251|80|1000|1|0|999701|-1|0|5:45|TestIconChest"
    _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
    _G.GetContainerItemLink = function(b, s)
        if b == 0 and s == 1 then return "|cffa335ee|Hitem:99701:0:0:0:0:0:0:0:80|h[TestIconChest]|h|r" end
        return nil
    end
    local _oCAP26, _oCAAT26, _oCAIS26 = _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier, _G.CustomAttuneItemStatus
    _G.CustomAttuneProgress = function(eid, sfx)
        if eid == 99701 then return 0, nil, 0, 0 end
        if _oCAP26 then return _oCAP26(eid, sfx) end
        return nil
    end
    _G.CustomAttuneAbsorbedTier = function(eid, sfx)
        if eid == 99701 then return 0 end
        if _oCAAT26 then return _oCAAT26(eid, sfx) end
        return nil
    end
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        if eid == 99701 then return true, false, 100, true end
        if _oCAIS26 then return _oCAIS26(eid, forge, sfx) end
        return false, false, 0, true
    end
    AttuneParser.forgeBag = { [0] = { [1] = 0 } }
    AttuneParser:InvalidateCaches(true)

    assert(_G._PH_REG["attune_parser"] and _G._PH_REG["attune_parser"].iconSmall,
        "AttuneParser must register PrimeHub tile with iconSmall")
    local apMM26 = _G.AttuneParserMinimapButton
    assert(apMM26 and apMM26:GetWidth() == 31 and apMM26._mmBorder and not apMM26._primeRing and not apMM26._primeBack,
        "AttuneParserMinimapButton must use single-circle 31x31 TrackingBorder without double slot_ring!")

    AttuneParser:OpenUI("bags")
    local apFrame = _G.AttuneParserFrame
    assert(apFrame and apFrame.tabBtns, "AttuneParserFrame must build tabBtns")
    local tabCount = 0
    for key, tb in pairs(apFrame.tabBtns) do
        tabCount = tabCount + 1
        assert(tb._scripts and tb._scripts.OnEnter, "Tab " .. tostring(key) .. " must have explanatory OnEnter tooltip")
    end
    assert(apFrame.tabBtns.bags._psGoldWash and apFrame.tabBtns.bags._psGoldLine,
        "Active tab bags must have softened gold wash and bottom line")
    assert(tabCount == 6, "Expected 6 main tabs in AttuneParserFrame, got " .. tabCount)

    local bagsP = apFrame.tabPanels.bags
    assert(bagsP and bagsP.rows and #(bagsP.rows) == 10, "BuildBagsTab should render 10 spacious rows with icons")
    AttuneParser:RefreshUI()
    local r1 = bagsP.rows[1]
    assert(r1.icBox and r1.ic and r1._item, "Bags row 1 must have item icon frame/texture and _item data")
    r1._scripts.OnEnter(r1)
    local ttAnc = GameTooltip:GetAnchorType()
    local ttPt, ttRel, ttRelPt = GameTooltip:GetPoint()
    assert(ttAnc == "ANCHOR_NONE" and ttRel == apFrame and (ttRelPt == "TOPRIGHT" or ttRelPt == "TOPLEFT"),
        "Bags row tooltip must anchor beside AttuneParserFrame, got " .. tostring(ttAnc) .. " / " .. tostring(ttRelPt))
    r1._scripts.OnLeave(r1)

    -- Encounter Journal & Auction overlay rows also create framed item icons
    _G.EncounterJournal:Show()
    AttuneParser:RefreshEJOverlay()
    local ejF = _G.AttuneParserEJOverlay
    assert(ejF and ejF.rows and ejF.rows[1].icBox and ejF.rows[1].ic, "AttuneParserEJOverlay rows must have item icon widgets")
    _G.AuctionFrame:Show()
    AttuneParser:RefreshAuctionHelper()
    if _G.AP_AuctionButton and not (_G.AP_AuctionFrame and _G.AP_AuctionFrame:IsShown()) then
        _G.AP_AuctionButton._scripts.OnClick(_G.AP_AuctionButton, "LeftButton")
    end
    local aucF = _G.AP_AuctionFrame
    assert(aucF and aucF.rows and aucF.rows[1].icBox and aucF.rows[1].ic, "AP_AuctionFrame rows must have item icon widgets")
    AttuneParser.Data.Items[99701] = nil
    AttuneParser.Data.ZoneItems[999701] = nil
    AttuneParser.Data.Zones[999701] = nil
    AttuneParser.forgeBag = {}
    _G.CustomAttuneProgress, _G.CustomAttuneAbsorbedTier, _G.CustomAttuneItemStatus = _oCAP26, _oCAAT26, _oCAIS26
    ''')

    if include_talorian:
        lua_ui.execute(r'''
        _G._FireEvent("ADDON_LOADED", "TalorianTP")
        _G._FireEvent("PLAYER_LOGIN")
        assert(_G._PH_REG["talorian_tp"] and _G._PH_REG["talorian_tp"].iconSmall,
            "TalorianTP must register PrimeHub tile with iconSmall")
        local tpMM26 = _G.TalorianMinimapButton
        assert(tpMM26 and tpMM26:GetWidth() == 31 and tpMM26._mmBorder and not tpMM26._primeRing and not tpMM26._primeBack,
            "TalorianMinimapButton must use single-circle 31x31 TrackingBorder without double slot_ring!")
        TalorianTP_DB.enabled = false
        tpMM26:UpdateVisualState()
        TalorianTP_DB.enabled = true
        tpMM26:UpdateVisualState()
        TalorianTP:OpenUI()
        local ui = _G.TalorianMainFrame
        assert(ui and ui.destButtons and #(ui.destButtons) == 24, "TalorianMainFrame must create 24 destination cards")
        local b1 = ui.destButtons[1]
        assert(b1._hlTex and b1.selBar and b1.progBg and b1.progBg:GetHeight() == 3,
            "Destination cards must have hover wash, selBar, and sleek 3px progBg")
        assert(b1.mBtn and b1.mBtn:GetAlpha() < 0.7,
            "Uncreated +M macro button must stay muted until hovered! alpha=" .. tostring(b1.mBtn and b1.mBtn:GetAlpha()))
        b1.mBtn._scripts.OnEnter(b1.mBtn)
        assert(b1.mBtn:GetAlpha() == 1.0, "+M macro button must reach full alpha on hover")
        b1.mBtn._scripts.OnLeave(b1.mBtn)
        for i, tb in ipairs(ui.tabs) do
            assert(tb._scripts and tb._scripts.OnEnter, "TalorianTP main tab " .. i .. " must have hover tooltip")
        end
        assert((ui.statusNote:GetText() or ""):find("ЛКМ по карточке") or (ui.statusNote:GetText() or ""):find("просмотр прогресса"),
            "Status note must be user-friendly")

        -- Tab 5 dungeon tiers preserve labels, apply rarity colors, and show check indicator on active tier
        ui.tabs[5]._scripts.OnClick(ui.tabs[5], "LeftButton")
        local foundTiers = {}
        for _, fr in ipairs(_G._FRAMES) do
            local txt = fr.txt and fr.txt:GetText() or ""
            for lv = 1, 4 do
                local expected = { [1]="1: Необычная", [2]="2: Эпическая", [3]="3: Легендарная", [4]="4: Титаническая" }
                if txt == expected[lv] and fr.chk then
                    foundTiers[lv] = fr
                end
            end
        end
        for lv = 1, 4 do
            assert(foundTiers[lv], "Tab 5 tier button " .. lv .. " with .chk indicator missing")
        end
        -- Check active indicator toggles cleanly when SC.dung.tier updates and serverPanel refreshes
        local sc = TalorianTP.serverCtrl
        sc.dung.tier = 3
        if ui.serverPanel and ui.serverPanel.Refresh then ui.serverPanel:Refresh() end
        assert(foundTiers[3].chk:IsShown() and not foundTiers[1].chk:IsShown(),
            "Only active dungeon difficulty button (tier 3) must display checkmark!")
        assert(foundTiers[3]._psGoldWash and foundTiers[3]._psGoldLine,
            "Active Tab 5 tier button must display softened PS gold wash & accent line")

        -- Analysis Explorer zone rows have hover scripts and item tooltips anchor beside window
        TalorianTP_ToggleAnalysisWindow()
        local af = _G.TalorianAnalysisFrame
        assert(af and af.zoneRows and af.zoneRows[1]._scripts.OnEnter, "Explorer zoneRows must have OnEnter hover")
        assert(af.itemRows and af.itemRows[1], "Explorer itemRows must exist")
        if af.itemRows[1].itemData then
            af.itemRows[1]._scripts.OnEnter(af.itemRows[1])
            local aAnc = GameTooltip:GetAnchorType()
            local _, aRel, aRelPt = GameTooltip:GetPoint()
            assert(aAnc == "ANCHOR_NONE" and aRel == af and (aRelPt == "TOPRIGHT" or aRelPt == "TOPLEFT"),
                "Explorer item tooltip must anchor beside frame, got " .. tostring(aAnc) .. " / " .. tostring(aRelPt))
            af.itemRows[1]._scripts.OnLeave(af.itemRows[1])
        end
        ''')
    # Simulated PrimeHub\tex\ enabled pass: verify ii_attune (distinct from hi_attune) & single-circle minimap buttons
    lua_ph = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua_ph.execute(WOW_SHIM)
    lua_ph.execute(r'''
    _G._PH_REG2 = {}
    _G.PrimeHub = {
        Register = function(_, def) if type(def) == "table" and def.id then _G._PH_REG2[def.id] = def end end,
    }
    local function wrapTex(t)
        local _oST = t.SetTexture
        function t:SetTexture(p, ...)
            _oST(self, p, ...)
            return true
        end
        function t:GetTexture() return self._tex end
        return t
    end
    local _oCT = UIParent.CreateTexture
    function UIParent:CreateTexture(nm, layer)
        return wrapTex(_oCT(self, nm, layer))
    end
    local _oCF = _G.CreateFrame
    function _G.CreateFrame(...)
        local fr = _oCF(...)
        local _oFCT = fr.CreateTexture
        function fr:CreateTexture(nm, layer)
            return wrapTex(_oFCT(self, nm, layer))
        end
        return fr
    end
    ''')
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua_ph.execute(fh.read())
    lua_ph.execute(r'''
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")
    local apReg = _G._PH_REG2["attune_parser"]
    assert(apReg and apReg.icon and apReg.icon:find("ii_attune", 1, true) and not apReg.icon:find("hi_attune", 1, true),
        "With PrimeHub textures, AttuneParser tile must use ii_attune (distinct from Poглощение hi_attune)! got=" .. tostring(apReg and apReg.icon))
    local apMM = _G.AttuneParserMinimapButton
    assert(apMM and apMM:GetWidth() == 31 and apMM._mmBorder and not apMM._primeRing and not apMM._primeBack,
        "With PrimeHub textures, AttuneParserMinimapButton must keep single-circle 31x31 TrackingBorder!")
    assert(apMM.icon:GetTexture():find("ii_attune", 1, true),
        "AttuneParserMinimapButton must show cropped ii_attune artwork! got=" .. tostring(apMM.icon:GetTexture()))
    local med = AttuneParser.Skin.MakeMedallion(UIParent, 28, "ii_attune", "FALLBACK", true)
    assert(med and med.icon and not med._ring,
        "MakeMedallion with PrimeHub art must not double-wrap inside slot_ring!")
    AttuneParser:OpenUI("bags")
    local apF2 = _G.AttuneParserFrame
    assert(apF2 and apF2._psBg and apF2._psHeadLine and apF2.tabBtns.bags._psP3,
        "With PrimeHub+PrimeBG textures, AttuneParserFrame must use bg_scene + Slice3 tabs!")
    assert(apF2.tabPanels.bags.rows[1]._psRowBg and apF2.tabPanels.bags.rows[1]._psRowHov,
        "With PrimeBG textures, list rows must use sculpted Slice3 row & row_hover!")
    assert(apF2.tabPanels.top.searchEdit == nil or apF2.tabPanels.top, "Top panel intact")
    ''')
    if include_talorian:
        lua_ph.execute(r'''
        _G._FireEvent("ADDON_LOADED", "TalorianTP")
        _G._FireEvent("PLAYER_LOGIN")
        local tpReg = _G._PH_REG2["talorian_tp"]
        assert(tpReg and tpReg.icon and tpReg.icon:find("hi_qnav", 1, true),
            "With PrimeHub textures, TalorianTP tile must keep compass hi_qnav! got=" .. tostring(tpReg and tpReg.icon))
        local tpMM = _G.TalorianMinimapButton
        assert(tpMM and tpMM:GetWidth() == 31 and tpMM._mmBorder and not tpMM._primeRing and not tpMM._primeBack,
            "With PrimeHub textures, TalorianMinimapButton must keep single-circle 31x31 TrackingBorder!")
        local tmed = TalorianTP.Skin.MakeMedallion(UIParent, 28, "hi_qnav", "FALLBACK", true)
        assert(tmed and tmed.icon and not tmed._ring,
            "TalorianTP MakeMedallion with PrimeHub art must not double-wrap inside slot_ring!")
        TalorianTP:OpenUI()
        local ui2 = _G.TalorianMainFrame
        assert(ui2 and ui2._psBg and ui2.tabs[1]._psP3 and ui2.destButtons[1]._psRowBg,
            "With PrimeHub+PrimeBG textures, TalorianMainFrame must use bg_scene, Slice3 tabs & Slice3 raid cards!")
        TalorianTP_ToggleAnalysisWindow()
        local af2 = _G.TalorianAnalysisFrame
        assert(af2 and af2._psBg and af2.zoneRows[1]._psRowBg and af2.searchEdit._psInBg,
            "With PrimeHub+PrimeBG textures, Explorer must use bg_scene, Slice3 zone cards & Slice3 search input!")
        ''')
    print("SUITE 26 UI OVERHAUL: PASSED (include_talorian=" + str(include_talorian) + ")")


def run_search_and_instance_explorer_tests(include_talorian=True):
    """Suite 27: Verify search EditBox click/focus, item-by-name search, and routing instance clicks to Items Explorer."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    lua.execute(r'''
    _G._PH_REG = {}
    _G.PrimeHub = {
        Register = function(_, def) if type(def) == "table" and def.id then _G._PH_REG[def.id] = def end end,
        SetStatus = function(_, id, txt) _G._PH_REG[id] = _G._PH_REG[id] or {}; _G._PH_REG[id]._st = txt end,
    }
    _G.EncounterJournal = CreateFrame("Frame", "EncounterJournal")
    _G.EncounterJournal:Hide()
    _G.AuctionFrame = CreateFrame("Frame", "AuctionFrame")
    ''')
    files = [
        *ap_toc_rels(),
    ]
    if include_talorian:
        files.extend([
            *ttp_toc_rels(),
        ])
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    lua.execute(r'''
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    if _G.TalorianTP then _G._FireEvent("ADDON_LOADED", "TalorianTP") end
    _G._FireEvent("PLAYER_LOGIN")

    -- Inject deterministic item + zone so search-by-item and instance click work identically standalone & integrated
    local TARGET_ZID = 4812 -- Icecrown Citadel
    AttuneParser.Data.ZoneItems[TARGET_ZID] = AttuneParser.Data.ZoneItems[TARGET_ZID] or {}
    table.insert(AttuneParser.Data.ZoneItems[TARGET_ZID], 1, 998701)
    AttuneParser.Data.Items[998701] = "4|4|5|4|277|80|1000|1|0|4812|-1|0|15:45|КракенТестШлем"
    local _oCAP = _G.CustomAttuneProgress
    _G.CustomAttuneProgress = function(eid, sfx)
        if eid == 998701 then return 0, nil, 0, 0 end
        if _oCAP then return _oCAP(eid, sfx) end
        return nil
    end
    _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
    _G.GetContainerItemLink = function(b, s)
        if b == 0 and s == 1 then return "|cffa335ee|Hitem:998701:0:0:0:0:0:0:0:80|h[КракенТестШлем]|h|r" end
        return nil
    end
    AttuneParser:InvalidateCaches(true)

    _G._EJ_CALLS = 0
    local origEJ = AttuneParser.OpenEncounterJournal
    AttuneParser.OpenEncounterJournal = function(self, ...)
        _G._EJ_CALLS = (_G._EJ_CALLS or 0) + 1
        return origEJ(self, ...)
    end
    local origTogEJ = AttuneParser.ToggleEncounterJournal
    AttuneParser.ToggleEncounterJournal = function(self, ...)
        _G._EJ_CALLS = (_G._EJ_CALLS or 0) + 1
        return origTogEJ(self, ...)
    end

    AttuneParser.serverAttuneLoaded = true
    AttuneParser:OpenUI("top")
    local apF = _G.AttuneParserFrame
    assert(apF and apF:IsShown(), "AttuneParserFrame must open!")
    assert(apF.ejBtn and apF.ejBtn.label and apF.ejBtn.label:GetText() == "Вещи инстов",
        "27.1: Header button must be labeled Вещи инстов! got=" .. tostring(apF.ejBtn and apF.ejBtn.label and apF.ejBtn.label:GetText()))

    local topPanel = apF.tabPanels.top
    local topSrch = _G.AttuneParserTopSearchBox
    assert(topSrch and topSrch:IsMouseEnabled(), "27.2: AttuneParserTopSearchBox must have EnableMouse(true)!")
    topSrch._scripts.OnMouseDown(topSrch)
    assert(topSrch:HasFocus(), "27.2: Clicking AttuneParserTopSearchBox must focus it!")

    assert(topPanel.rows[1].ejBtn.label:GetText() == "Вещи",
        "27.2b: Row action button must say Вещи!")

    -- Type an item name that does NOT match zone name
    topSrch:SetText("кракентест")
    topSrch._scripts.OnTextChanged(topSrch)
    _G._TIME = (_G._TIME or 0) + 0.25
    for _, f in ipairs(_G._FRAMES) do
        if f._scripts and f._scripts.OnUpdate then
            f._scripts.OnUpdate(f, 0.25)
        end
    end
    assert(topPanel.data and #topPanel.data >= 1, "27.3: Searching by item name must return matching instance(s)!")
    local hitRow = nil
    for idx = 1, #topPanel.data do
        local rd = topPanel.data[idx]
        if rd.kind == "zone" and rd.zone.zoneId == TARGET_ZID then
            hitRow = { idx = idx, data = rd }
            break
        end
    end
    assert(hitRow and hitRow.data.matchedByItem and hitRow.data.matchCount >= 1,
        "27.3b: Instance 4812 must match item КракенТестШлем!")
    local visRow = topPanel.rows[1]
    assert(visRow and visRow._rowData and visRow._rowData.matchCount >= 1 and visRow.subTxt:GetText():find("Совп:", 1, true),
        "27.3c: Visible row must show Совп: badge when matched by item! got=" .. tostring(visRow and visRow.subTxt:GetText()))

    -- Clicking the instance row must open Вещи по инстам, NOT EncounterJournal
    visRow._scripts.OnClick(visRow, "LeftButton")
    assert(_G._EJ_CALLS == 0, "27.4: Clicking instance row must NOT open EncounterJournal! _EJ_CALLS=" .. tostring(_G._EJ_CALLS))
    ''')

    if include_talorian:
        lua.execute(r'''
        local af = _G.TalorianAnalysisFrame
        assert(af and af:IsShown(), "27.5: Integrated instance click must open TalorianAnalysisFrame!")
        assert(not _G.EncounterJournal:IsShown(), "27.5b: EncounterJournal must remain closed!")
        local expSrch = _G.TalorianExplorerSearchBox
        assert(expSrch and expSrch:IsMouseEnabled(), "27.5c: TalorianExplorerSearchBox must have EnableMouse(true)!")
        expSrch._scripts.OnMouseDown(expSrch)
        assert(expSrch:HasFocus(), "27.5d: Clicking TalorianExplorerSearchBox must focus it!")
        assert(af.itemRows[1] and af.itemRows[1]:IsShown() and af.itemRows[1].itemData,
            "27.5e: TalorianAnalysisFrame must populate matching item rows!")
        -- Plain Left-click on item opens ItemRef inspect tooltip
        _G._LAST_ITEMREF = nil
        _G.ItemRefTooltip:Hide()
        af.itemRows[1]._scripts.OnClick(af.itemRows[1], "LeftButton")
        assert(_G._LAST_ITEMREF and _G.ItemRefTooltip:IsShown(),
            "27.5f: Left-clicking item in Explorer must open ItemRefTooltip preview!")
        -- Header button toggle closes when open, opens when closed
        _G.AttuneParserFrame.ejBtn._scripts.OnClick(_G.AttuneParserFrame.ejBtn, "LeftButton")
        assert(not af:IsShown() and _G._EJ_CALLS == 0, "27.5g: Header button must toggle Вещи инстов cleanly!")
        _G.AttuneParserFrame.ejBtn._scripts.OnClick(_G.AttuneParserFrame.ejBtn, "LeftButton")
        assert(af:IsShown() and _G._EJ_CALLS == 0, "27.5h: Header button re-opens Вещи инстов!")
        -- Right-click still preserves EncounterJournal fallback
        _G.AttuneParserFrame.ejBtn._scripts.OnClick(_G.AttuneParserFrame.ejBtn, "RightButton")
        assert(_G._EJ_CALLS >= 1 and _G.EncounterJournal:IsShown(), "27.5i: Header Right-click keeps optional EJ fallback!")
        ''')
    else:
        lua.execute(r'''
        local stf = _G.AttuneParserInstanceFrame
        assert(stf and stf:IsShown(), "27.5-standalone: Instance click must open AttuneParserInstanceFrame!")
        assert(not _G.EncounterJournal:IsShown(), "27.5b-standalone: EncounterJournal must remain closed!")
        local stSrch = _G.AttuneParserInstanceSearchBox
        assert(stSrch and stSrch:IsMouseEnabled(), "27.5c-standalone: AttuneParserInstanceSearchBox must have EnableMouse(true)!")
        stSrch._scripts.OnMouseDown(stSrch)
        assert(stSrch:HasFocus(), "27.5d-standalone: Clicking AttuneParserInstanceSearchBox must focus it!")
        assert(stf.zoneRows[1] and stf.zoneRows[1]:IsShown() and stf.itemRows[1] and stf.itemRows[1]:IsShown(),
            "27.5e-standalone: Standalone instance explorer must show zone & item rows!")
        _G._LAST_ITEMREF = nil
        _G.ItemRefTooltip:Hide()
        stf.itemRows[1]._scripts.OnClick(stf.itemRows[1], "LeftButton")
        assert(_G._LAST_ITEMREF and _G.ItemRefTooltip:IsShown(),
            "27.5f-standalone: Left-clicking item in standalone explorer must open ItemRefTooltip!")
        _G.AttuneParserFrame.ejBtn._scripts.OnClick(_G.AttuneParserFrame.ejBtn, "LeftButton")
        assert(not stf:IsShown() and _G._EJ_CALLS == 0, "27.5g-standalone: Header button must toggle standalone Вещи инстов!")
        ''')

    lua.execute(r'''
    -- Clear search and verify Bags tab instance item click also opens Instance Explorer instead of EJ
    local ejBeforeBags = _G._EJ_CALLS
    AttuneParser:OpenUI("bags")
    local bagsPanel = _G.AttuneParserFrame.tabPanels.bags
    local bagRow = bagsPanel.rows[1]
    assert(bagRow and bagRow:IsShown() and bagRow._item and bagRow._item.primaryZone == 4812,
        "27.6: Bags tab must show our test instance item!")
    bagRow._scripts.OnClick(bagRow, "LeftButton")
    assert(_G._EJ_CALLS == ejBeforeBags, "27.6b: Bags item click must NOT open EncounterJournal!")
    ''')
    print("SUITE 27 SEARCH & INSTANCE EXPLORER: PASSED (include_talorian=" + str(include_talorian) + ")")


def run_world_boss_portraits_and_timers_tests():
    """Suite 28: Verify World Boss timers never vanish when 40/40 are ready, deduplicate aliases, and render EJ portraits."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    lua.execute(r'''
    _G._PH_REG = {}
    _G.PrimeHub = {
        Register = function(_, def) if type(def) == "table" and def.id then _G._PH_REG[def.id] = def end end,
        SetStatus = function() end,
    }
    _G.JOURNALENCOUNTER = nil
    _G._WT_OPENED_TAB = nil
    _G._WT_SELECTED = nil
    _G.WaveTrial = {
        enabled = true,
        D = {},
        UI = { SelectBoss = function(idx) _G._WT_SELECTED = idx end },
        Open = function(tab) _G._WT_OPENED_TAB = tab end,
        RequestBosses = function() _G._WT_REQ_COUNT = (_G._WT_REQ_COUNT or 0) + 1 end,
    }
    ''')
    for rel in [
        *ap_toc_rels(),
    ]:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    lua.execute(r'''
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")

    -- Case 1: Fresh repack state (NO JOURNALENCOUNTER, NO active cooldowns -> 40/40 ready)
    AttuneParser:OpenUI("server")
    local srvPanel = _G.AttuneParserFrame.tabPanels.server
    assert(srvPanel and srvPanel:IsShown(), "28.1: Server tab must open!")
    assert(srvPanel.wbData and #srvPanel.wbData == 40,
        "28.1b: With 0 active cooldowns and no JOURNALENCOUNTER, Tab 6 must still show all 40 bosses! got=" .. tostring(srvPanel.wbData and #srvPanel.wbData))
    local r1 = srvPanel.wbRows[1]
    assert(r1 and r1:IsShown() and r1.porFrame and r1.por and r1.por._tex,
        "28.1c: First boss row must display portrait texture!")
    assert(r1.por._tex:lower():find("smashspite", 1, true),
        "28.1d: Boss #1 portrait must resolve to ui-ej-boss-smashspite! got=" .. tostring(r1.por._tex))
    assert(r1.nm:GetText():find("Хмуродроб Лютый", 1, true) and r1.cd:GetText():find("Готов", 1, true),
        "28.1e: Boss #1 must show Хмуродроб Лютый + Готов!")

    -- Case 2: Active cooldowns via ASMSG_WB_CD must sort cooldowns on top AND deduplicate against 40 builtin bosses
    _G._TIME = 1000
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WB_CD", "1000\t1\t910060:1120;909999:1060", "UNKNOWN", "TestHero")
    _G._TIME = 1000.2
    for _, f in ipairs(_G._FRAMES) do
        if f._scripts and f._scripts.OnUpdate then f._scripts.OnUpdate(f, 0.2) end
    end
    assert(#srvPanel.wbData == 41,
        "28.2: 1 boss cooldown + 1 marathon + 39 ready builtin bosses = 41 rows (no duplicate #1)! got=" .. tostring(#srvPanel.wbData))
    assert(srvPanel.wbData[1].isMarathon == true, "28.2b: Marathon timer sorts first!")
    assert(srvPanel.wbData[2].idx == 1 and not srvPanel.wbData[2].ready,
        "28.2c: Active boss cooldown sorts before ready bosses!")

    -- Case 3: New WaveTrial R2 protocol (ASMSG_WV2_WEEK + ASMSG_WV2_WBOSS + ASMSG_WV2_INFO_END) updates custom portrait + CD
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WV2_WEEK", "1\t202649\t1000\t5000\t4000", "UNKNOWN", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WV2_WBOSS", "1\t2\t0\t911001\t555\t1300\tInterface\\WaveR2\\Portraits\\rokmora_custom\tРокмора Серверная", "UNKNOWN", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WV2_INFO_END", "1", "UNKNOWN", "TestHero")
    _G._TIME = 1000.4
    for _, f in ipairs(_G._FRAMES) do
        if f._scripts and f._scripts.OnUpdate then f._scripts.OnUpdate(f, 0.2) end
    end
    local foundRokmora = nil
    for _, b in ipairs(srvPanel.wbData) do
        if b.idx == 2 then foundRokmora = b; break end
    end
    assert(foundRokmora and foundRokmora.name == "Рокмора Серверная" and not foundRokmora.ready,
        "28.3: ASMSG_WV2_WBOSS must update boss #2 name and readyUnix cooldown!")
    assert(foundRokmora.portrait == "Interface\\WaveR2\\Portraits\\rokmora_custom",
        "28.3b: Server icon from ASMSG_WV2_WBOSS must take priority! got=" .. tostring(foundRokmora.portrait))

    -- Case 4: Row OnEnter tooltip & OnClick WaveTrial navigation work cleanly
    local okTT = pcall(srvPanel.wbRows[2]._scripts.OnEnter, srvPanel.wbRows[2])
    assert(okTT, "28.4: Hovering boss row tooltip must execute cleanly!")
    srvPanel.wbRows[2]._scripts.OnClick(srvPanel.wbRows[2], "LeftButton")
    assert(_G._WT_OPENED_TAB == 2 and _G._WT_SELECTED ~= nil,
        "28.4b: Clicking boss row must open WaveTrial boss tab & select clicked boss!")
    ''')
    print("SUITE 28 WORLD BOSS PORTRAITS & TIMERS: PASSED")


def run_prime_clarity_ui_tests(include_talorian=True):
    """Suite 29: Verify Prime-clarity UI polish, Normal/Heroic color tokens, '='-free zone tooltips & buff-safe anchors."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    files = [
        *ap_toc_rels(),
    ]
    if include_talorian:
        files.extend([
            *ttp_toc_rels(),
        ])
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    lua.execute(r'''
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    if _G.TalorianTP then _G._FireEvent("ADDON_LOADED", "TalorianTP") end
    _G._FireEvent("PLAYER_LOGIN")

    -- Capture GameTooltip lines & double lines cleanly for zone hover assertion
    local ttLines, ttDoubles = {}, {}
    local _origAddLine = GameTooltip.AddLine
    local _origAddDbl = GameTooltip.AddDoubleLine
    local _origSetText = GameTooltip.SetText
    GameTooltip.SetText = function(self, t, ...) ttLines = { tostring(t or "") }; ttDoubles = {}; if _origSetText then _origSetText(self, t, ...) end end
    GameTooltip.AddLine = function(self, t, ...) table.insert(ttLines, tostring(t or "")); if _origAddLine then _origAddLine(self, t, ...) end end
    GameTooltip.AddDoubleLine = function(self, l, r, ...) table.insert(ttDoubles, { tostring(l or ""), tostring(r or "") }); if _origAddDbl then _origAddDbl(self, l, r, ...) end end

    AttuneParser.serverAttuneLoaded = true
    AttuneParser:OpenUI("top")
    local apF = _G.AttuneParserFrame
    assert(apF and apF.subText and not (apF.subText:GetText() or ""):find("В базе:", 1, true),
        "29.1: AttuneParserFrame header subText must stay uncluttered!")
    local tp = apF.tabPanels.top
    assert(tp and tp.rows and #tp.rows >= 1, "29.1b: Top rows must exist")

    -- Verify FormatZoneSubline omits "- 1 сложность" on single-diff TBC raids & renders sky-blue/amber об/гер tags
    local sawColorSplit = false
    for idx = 1, math.min(#(tp.data or {}), #tp.rows) do
        local d = tp.data[idx]
        if d and d.kind == "zone" then
            local sub = tp.rows[idx].subTxt:GetText() or ""
            assert(not sub:find("1 сложность", 1, true), "29.2: Single-diff raids must NOT show '- 1 сложность'! got=" .. sub)
            assert(not sub:find("Обыч.:", 1, true) and not sub:find("Героич.:", 1, true),
                "29.2b: Dungeon subline must NOT use jammed 'Обыч.:'/'Героич.:'! got=" .. sub)
            if sub:find("cff7dd3fc", 1, true) or sub:find("cfffbbf24", 1, true) then
                sawColorSplit = true
            end
        end
    end
    assert(sawColorSplit, "29.2c: At least one visible multi-diff zone must show Normal/Heroic color split!")

    -- Trigger hover tooltip on first zone row -> must use AddDoubleLine, zero "=" debug strings, buff-safe Y offset
    local r1 = tp.rows[1]
    assert(r1._rowData and r1._rowData.kind == "zone", "29.3: Row 1 must hold zone data")
    r1._scripts.OnEnter(r1)
    assert(#ttDoubles >= 3, "29.3b: Zone tooltip must format stats/diffs cleanly with AddDoubleLine! got=" .. #ttDoubles)
    for _, line in ipairs(ttLines) do
        assert(not line:find("Обычный=", 1, true) and not line:find("нов=", 1, true) and not line:find("ставка=", 1, true),
            "29.3c: Zone tooltip AddLine must NOT contain raw '=' strings! got=" .. line)
    end
    for _, pair in ipairs(ttDoubles) do
        assert(not pair[1]:find("=", 1, true) and not pair[2]:find("=", 1, true),
            "29.3d: Zone tooltip AddDoubleLine must NOT contain '=' debug text! got=" .. pair[1] .. " / " .. pair[2])
    end
    local _, ttRel, ttRelPt, _, ttY = GameTooltip:GetPoint()
    assert(ttRel == apF and (ttRelPt == "TOPRIGHT" or ttRelPt == "TOPLEFT") and (not ttY or ttY <= -40),
        "29.3e: Tooltip must stay anchored to frame below buff strip! relPt=" .. tostring(ttRelPt) .. " dy=" .. tostring(ttY))
    r1._scripts.OnLeave(r1)
    ''')
    if include_talorian:
        lua.execute(r'''
        TalorianTP:OpenUI()
        local ui = _G.TalorianMainFrame
        assert(ui and ui.raidDiffBtns and ui.raidDiffBtns[1].baseLabel:find("cff7dd3fc", 1, true)
            and ui.raidDiffBtns[3].baseLabel:find("cfffbbf24", 1, true),
            "29.4: TalorianTP raid difficulty buttons must color-code Normal (blue) vs Heroic (amber)!")
        assert(ui.dungeonDiffBtns and ui.dungeonDiffBtns[1].baseLabel:find("cff7dd3fc", 1, true)
            and ui.dungeonDiffBtns[2].baseLabel:find("cfffbbf24", 1, true),
            "29.4b: TalorianTP dungeon difficulty buttons must color-code Normal (blue) vs Heroic (amber)!")
        assert(not (ui.subTarget:GetText() or ""):find("клик по карточке сразу", 1, true),
            "29.4c: TalorianMainFrame header subTarget must remain concise!")
        ''')
    print("SUITE 29 PRIME CLARITY UI: PASSED (include_talorian=" + str(include_talorian) + ")")


def run_full_ui_harmonization_tests(include_talorian=True):
    """Suite 30: Verify unified Prime skin across secondary tabs/drawers, button hierarchy, empty-state resets & Talorian onlyNeeded filter."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    files = [
        *ap_toc_rels(),
    ]
    if include_talorian:
        files.extend([
            *ttp_toc_rels(),
        ])
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    lua.execute(r'''
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    if _G.TalorianTP then _G._FireEvent("ADDON_LOADED", "TalorianTP") end
    _G._FireEvent("PLAYER_LOGIN")

    -- 30.1: Button visual hierarchy (tabs vs filter pills vs action buttons) & empty-state in Top tab
    AttuneParser.serverAttuneLoaded = true
    AttuneParser:OpenUI("top")
    local apF = _G.AttuneParserFrame
    assert(apF.tabBtns.top._psIsTab == true and apF.ejBtn._psIsPill ~= true,
        "30.1: Main tabs must carry _psIsTab while header action buttons remain full action weight!")
    local tp = apF.tabPanels.top
    assert(tp._kindBtn and tp._kindBtn._psIsPill == true,
        "30.1b: Secondary filter pills must carry _psIsPill hierarchy flag!")
    assert(tp._emptyBox and not tp._emptyBox:IsShown(), "30.1c: Top empty-state must start hidden when rows exist")

    local srch = _G.AttuneParserTopSearchBox
    srch:SetText("несуществующийтест999")
    srch._scripts.OnTextChanged(srch)
    _G._TIME = (_G._TIME or 0) + 0.25
    for _, fr in ipairs(_G._FRAMES) do
        if fr._scripts and fr._scripts.OnUpdate then fr._scripts.OnUpdate(fr, 0.25) end
    end
    assert(#(tp.data or {}) == 0 and tp._emptyBox:IsShown(),
        "30.1d: Empty search in Top must display empty-state box with reset CTA!")
    srch:SetText("")
    srch._scripts.OnTextChanged(srch)
    _G._TIME = (_G._TIME or 0) + 0.25
    for _, fr in ipairs(_G._FRAMES) do
        if fr._scripts and fr._scripts.OnUpdate then fr._scripts.OnUpdate(fr, 0.25) end
    end
    assert(#(tp.data or {}) > 0 and not tp._emptyBox:IsShown(),
        "30.1e: Clearing search must restore rows and hide empty-state box!")
    ''')

    if not include_talorian:
        lua.execute(r'''
        AttuneParser:OpenInstanceItems(4812)
        local instF = _G.AttuneParserInstanceFrame
        assert(instF and instF:IsShown() and instF._emptyBox, "30.2: Standalone InstanceFrame must build _emptyBox!")
        assert(instF.statusBtns[1]._psIsPill == true, "30.2b: Standalone status filter must use pill weight!")
        assert(instF.itemRows and instF.itemRows[1] and instF.itemRows[1].bar,
            "30.2c: Standalone item rows must have left color status bar!")
        ''')
    else:
        lua.execute(r'''
        TalorianTP:OpenUI()
        local ui = _G.TalorianMainFrame
        assert(ui._navDiv and ui.raidDiffBtns[1]._psIsPill == true and ui.needRaidBtn and ui.needDungBtn and ui._emptyBox,
            "30.3: TalorianMainFrame must include navigation divider, pill diffs, onlyNeeded toggles, and emptyBox!")
        local fullCount = #AttuneParser and 0
        local origGZA = AttuneParser.GetZoneAnalysis
        AttuneParser.GetZoneAnalysis = function(self, zid, opts)
            return { totalPool = 10, completedCount = 10, newCount = 0, forgeCount = 0, randomSuffixNew = 0, randomSuffixForge = 0, modeAvailable = true }
        end
        ui.needRaidBtn._scripts.OnClick(ui.needRaidBtn)
        assert(TalorianTP_DB.onlyNeeded == true and ui._emptyBox:IsShown(),
            "30.3b: Turning on onlyNeeded when all zones are 100% done must filter list & show empty-state box!")
        ui.needRaidBtn._scripts.OnClick(ui.needRaidBtn)
        AttuneParser.GetZoneAnalysis = origGZA
        ui:RefreshButtons()
        assert(TalorianTP_DB.onlyNeeded == false and not ui._emptyBox:IsShown(),
            "30.3c: Toggling onlyNeeded off must restore raid cards cleanly!")

        TalorianTP_ToggleAnalysisWindow()
        local af = _G.TalorianAnalysisFrame
        assert(af and af.kindBtns and af.kindBtns[1]._psIsPill == true and af._emptyBox,
            "30.4: TalorianAnalysisFrame must use pill filters and build empty-state box!")
        assert(af.itemRows and af.itemRows[1] and af.itemRows[1].bar,
            "30.4b: Explorer item rows must include left color status bar!")
        local ae = _G.TalorianExplorerSearchBox
        ae:SetText("несуществующаявещь999")
        ae._scripts.OnTextChanged(ae)
        assert(af._emptyBox:IsShown(), "30.4c: Empty search in Explorer must show _emptyBox reset CTA!")
        af.clearSearchBtn._scripts.OnClick(af.clearSearchBtn)
        assert(not af._emptyBox:IsShown(), "30.4d: Clearing Explorer search must restore items and hide _emptyBox!")
        ''')
    print("SUITE 30 FULL UI HARMONIZATION: PASSED (include_talorian=" + str(include_talorian) + ")")


def run_audit_bugfixes_and_server_perf_tests(include_talorian=True):
    """Suite 31: Verify v1.3.14 / v4.3.11 real-client bugfixes, server pacing, M+ key listener, Paragon/PrimeHub sync & single-pass OpenUI."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    files = [
        *ap_toc_rels(),
    ]
    if include_talorian:
        files.extend([
            *ttp_toc_rels(),
        ])
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    lua.execute(r'''
    local phReg = {}
    _G._phRefreshCnt = 0
    _G.PrimeHub = {
        Register = function(self, cfg) phReg[cfg.id] = cfg end,
        Refresh = function(self) _G._phRefreshCnt = _G._phRefreshCnt + 1 end,
    }
    local paragonToggled = 0
    _G.ParagonUI = { Toggle = function() paragonToggled = paragonToggled + 1 end }

    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    if _G.TalorianTP then _G._FireEvent("ADDON_LOADED", "TalorianTP") end
    _G._FireEvent("PLAYER_LOGIN")

    -- 31.1: QUEST_QUERY_COMPLETE must NOT crash on nil global sourceCache and must clear AP._mem caches
    AttuneParser._mem.sourceCache[99991] = { dummy = true }
    AttuneParser._mem.heavyQuestCache()[99991] = true
    local attUpdReason = nil
    AttuneParser:RegisterCallback("ATTUNE_UPDATED", function(_, r) attUpdReason = r end)
    _G._FireEvent("QUEST_QUERY_COMPLETE")
    assert(AttuneParser._mem.sourceCache[99991] == nil and AttuneParser._mem.heavyQuestCache()[99991] == nil,
        "31.1: QUEST_QUERY_COMPLETE must clear AP._mem.sourceCache and heavyQuestCache without error!")
    assert(attUpdReason == "QUEST_QUERY_COMPLETE", "31.1b: QUEST_QUERY_COMPLETE must fire ATTUNE_UPDATED!")

    -- 31.2: CHAT_MSG_ADDON accepts empty-sender server packets and blocks spoofed WHISPER packets
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_SUMMARY", "12:100:3:20:2", "UNKNOWN", "")
    assert(AttuneParser.serverSummary and AttuneParser.serverSummary.doneBase == 12,
        "31.2: Empty-sender server ASMSG_ATC_SUMMARY must be accepted!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_SUMMARY", "99:100:9:20:2", "WHISPER", "EvilSpoofer")
    assert(AttuneParser.serverSummary.doneBase == 12,
        "31.2b: Spoofed WHISPER ASMSG_ATC_SUMMARY from another player must be ignored!")

    -- 31.3: UNIT_AURA detects Elixir of Double XP (900211) and fires DAILY_GIFT_UPDATED
    local giftFired = 0
    AttuneParser:RegisterCallback("DAILY_GIFT_UPDATED", function() giftFired = giftFired + 1 end)
    local origUnitAura = _G.UnitAura
    _G.UnitAura = function(unit, idx, flt)
        if unit == "player" and idx == 1 then
            return "Эликсир двойного опыта", "", "", 0, nil, 3600, (_G._TIME or 0) + 1800, "player", nil, nil, 900211
        end
        return nil
    end
    _G._FireEvent("UNIT_AURA", "player")
    _G._TIME = (_G._TIME or 0) + 0.30
    for _, fr in ipairs(_G._FRAMES) do
        if fr._scripts and fr._scripts.OnUpdate then fr._scripts.OnUpdate(fr, 0.30) end
    end
    _G.UnitAura = origUnitAura
    assert(giftFired >= 1 and AttuneParser.activeGift and AttuneParser.activeGift.hasExpElixir == true,
        "31.3: Drinking Elixir of Double XP must fire DAILY_GIFT_UPDATED!")

    -- 31.4: RequestServerSync(true) paces secondary packets through queue (no 12-packet 1-frame burst)
    local sentBurst = {}
    local origSSM = _G.SendServerMessage
    _G.SendServerMessage = function(p, b) table.insert(sentBurst, p) end
    AttuneParser:RequestServerSync(true)
    assert(#sentBurst <= 3 and sentBurst[1] == "ACMSG_ATC_SUMMARY",
        "31.4: RequestServerSync(true) must pace secondary packets via queue (no 12-packet burst)! Got " .. tostring(#sentBurst))
    for step = 1, 14 do
        _G._TIME = (_G._TIME or 0) + 0.55
        for _, fr in ipairs(_G._FRAMES) do
            if fr._scripts and fr._scripts.OnUpdate then fr._scripts.OnUpdate(fr, 0.55) end
        end
    end
    _G.SendServerMessage = origSSM
    assert(#sentBurst >= 10, "31.4b: Queued sync packets must drain cleanly over OnUpdate ticks! Got " .. tostring(#sentBurst))

    -- 31.5: TopTab empty-state reset button uses GetScript("OnClick"), NOT ._scripts.OnClick
    AttuneParser.serverAttuneLoaded = true
    AttuneParser:OpenUI("top")
    local tp = _G.AttuneParserFrame.tabPanels.top
    local srch = _G.AttuneParserTopSearchBox
    srch:SetText("несуществующийинст999")
    srch:GetScript("OnTextChanged")(srch)
    _G._TIME = (_G._TIME or 0) + 0.25
    for _, fr in ipairs(_G._FRAMES) do
        if fr._scripts and fr._scripts.OnUpdate then fr._scripts.OnUpdate(fr, 0.25) end
    end
    assert(tp._emptyBox and tp._emptyBox:IsShown(), "31.5: Empty search must show TopTab _emptyBox")
    local emptyResetBtn = nil
    for _, ch in ipairs(_G._FRAMES or {}) do
        if ch._parent == tp._emptyBox and ch.GetScript and type(ch:GetScript("OnClick")) == "function" then
            emptyResetBtn = ch
            break
        end
    end
    assert(emptyResetBtn ~= nil, "31.5b: _emptyBox must contain reset CTA button")
    emptyResetBtn:GetScript("OnClick")(emptyResetBtn)
    assert(srch:GetText() == "" and not tp._emptyBox:IsShown(),
        "31.5c: Clicking _emptyBox reset CTA via GetScript('OnClick') must clear search and restore rows!")

    -- 31.6: Passive ASMSG_MKEY_STATE listener + PrimeHub avail/badge/Refresh + ParagonUI.Toggle button
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_MKEY_STATE", "14\t16\t12\t1\t5\tКузня Крови", "UNKNOWN", "")
    local mk = AttuneParser:GetMKeySummary()
    assert(mk.loaded == true and mk.level == 14 and mk.chest == true and mk.dungeon == "Кузня Крови",
        "31.6: Passive ASMSG_MKEY_STATE must populate AP:GetMKeySummary()!")

    local apTile = phReg["attune_parser"]
    assert(apTile and type(apTile.avail) == "function" and apTile.avail() == true,
        "31.6b: PrimeHub attune_parser tile must expose avail() returning true by default!")
    assert((apTile.badge() or 0) >= 1,
        "31.6c: PrimeHub attune_parser badge must include daily M+ key chest!")
    AttuneParser:SetSetting("showPrimeHub", false)
    assert(apTile.avail() == false, "31.6d: Disabling showPrimeHub must make PrimeHub avail() return false!")
    AttuneParser:SetSetting("showPrimeHub", true)

    local phBefore = _G._phRefreshCnt
    AttuneParser:Fire("MILESTONES_UPDATED")
    _G._TIME = (_G._TIME or 0) + 0.30
    for _, fr in ipairs(_G._FRAMES) do
        if fr._scripts and fr._scripts.OnUpdate then fr._scripts.OnUpdate(fr, 0.30) end
    end
    assert(_G._phRefreshCnt > phBefore, "31.6e: MILESTONES_UPDATED must trigger debounced PrimeHub:Refresh()!")

    AttuneParser:OpenUI("summary")
    local c3 = _G.AttuneParserFrame.tabPanels.summary._c3
    assert(c3 and c3._paragonBtn and c3._paragonBtn:IsShown(),
        "31.6f: Summary Card 3 must display Paragon quick button when ParagonUI.Toggle exists!")
    c3._paragonBtn:GetScript("OnClick")(c3._paragonBtn)
    assert(paragonToggled == 1, "31.6g: Clicking Paragon button must invoke ParagonUI.Toggle()!")

    -- 31.7: Sets tab RenderLeft preserves PS.StyleScrollRow via _selBg / _selBar
    AttuneParser:OpenUI("sets")
    local setsP = _G.AttuneParserFrame.tabPanels.sets
    assert(setsP and setsP.lRows and setsP.lRows[1] and setsP.lRows[1]._selBg and setsP.lRows[1]._selBar,
        "31.7: Sets left rows must use persistent _selBg/_selBar instead of clobbering SetBackdrop!")
    ''')

    if not include_talorian:
        lua.execute(r'''
        -- 31.8: Standalone AttuneParserInstanceFrame keeps 100%-completed instances in zone list
        local origGZA = AttuneParser.GetZoneAnalysis
        AttuneParser.GetZoneAnalysis = function(self, zid, opts)
            local r = origGZA(self, zid, opts)
            if zid == 4812 and r then
                r.newCount = 0; r.forgeCount = 0; r.completedCount = r.totalPool; r.totalRemainStats = 0
            end
            return r
        end
        AttuneParser:OpenInstanceItems(4812, { status = "all" })
        local instF = _G.AttuneParserInstanceFrame
        local foundIcc = false
        for _, zr in ipairs(instF.zoneRows or {}) do
            if zr:IsShown() and zr.zoneRec and zr.zoneRec.zoneId == 4812 then foundIcc = true end
        end
        AttuneParser.GetZoneAnalysis = origGZA
        assert(foundIcc, "31.8: Standalone InstanceFrame must keep completed (0 new, 0 forge) zones visible!")
        ''')
    else:
        lua.execute(r'''
        -- 31.9: TalorianTP per-difficulty lockout accuracy (10-arg GetSavedInstanceInfo)
        local origGNSI = _G.GetNumSavedInstances
        local origGSII = _G.GetSavedInstanceInfo
        _G.GetNumSavedInstances = function() return 2 end
        _G.GetSavedInstanceInfo = function(idx)
            if idx == 1 then
                -- ICC 10-man normal lock (7th arg = instanceIDMostSig)
                return "Цитадель Ледяной Короны", 101, 86400, 1, true, false, 0, true, 10, "10 игроков"
            else
                -- Forge of Souls Heroic lock
                return "Кузня Душ", 102, 43200, 2, true, false, 0, false, 5, "Героический"
            end
        end
        TalorianTP.RefreshRaidLocks()
        assert(TalorianTP.IsInstanceLocked("Цитадель Ледяной Короны", 1, true, "WotLK") == true,
            "31.9a: ICC 10-man lock must lock 10 об (diff 1)!")
        assert(TalorianTP.IsInstanceLocked("Цитадель Ледяной Короны", 2, true, "WotLK") == false,
            "31.9b: ICC 10-man lock must NOT falsely lock 25 об (diff 2)!")
        assert(TalorianTP.IsInstanceLocked("Кузня Душ", 2, false, "WotLK") == true,
            "31.9c: 5-man heroic lock must lock Heroic (diff 2)!")
        assert(TalorianTP.IsInstanceLocked("Кузня Душ", 1, false, "WotLK") == false,
            "31.9d: 5-man heroic lock must NOT falsely lock Normal (diff 1)!")
        _G.GetNumSavedInstances = origGNSI
        _G.GetSavedInstanceInfo = origGSII
        TalorianTP.RefreshRaidLocks()

        -- 31.10: TalorianTP statusBtn updates TalorianMinimapButton visual state & PrimeHub
        TalorianTP:OpenUI()
        local ui = _G.TalorianMainFrame
        local mm = _G.TalorianMinimapButton
        assert(mm and TalorianTP._minimapBtn == mm, "31.10a: CreateMinimapButton must store TalorianTP._minimapBtn!")
        local desatVal = nil
        mm.icon.SetDesaturated = function(self, v) desatVal = v end
        local phBeforeT = _G._phRefreshCnt
        ui.statusBtn:GetScript("OnClick")(ui.statusBtn)
        assert(TalorianTP_DB.enabled == false and desatVal == true,
            "31.10b: Clicking statusBtn off must desaturate TalorianMinimapButton!")
        assert(_G._phRefreshCnt > phBeforeT, "31.10c: Clicking statusBtn must refresh PrimeHub tile!")
        ui.statusBtn:GetScript("OnClick")(ui.statusBtn)
        assert(TalorianTP_DB.enabled == true and desatVal == false,
            "31.10d: Clicking statusBtn back on must restore TalorianMinimapButton!")

        -- 31.11: MakeUiCheck highlight texture is non-nil (WHITE nil global fixed)
        TalorianTP:OpenUI(4)
        local foundCheckHl = false
        for _, fr in ipairs(_G._FRAMES or {}) do
            if fr.UpdateState and fr._parent and fr._parent._parent == ui.settingsPanel then
                for _, rg in ipairs(_G._REGIONS or {}) do
                    if rg._parent == fr and rg._kind == "Texture" and rg._tex == "Interface\\Buttons\\WHITE8X8" then
                        foundCheckHl = true
                        break
                    end
                end
            end
        end
        assert(foundCheckHl, "31.11: Tab 4 MakeUiCheck highlight texture must be WHITE8X8 (not nil WHITE)!")

        -- 31.12: SC:CaptureBuildPreset resolves real spec name (not nil GetSpecName)
        local origGTTI = _G.GetTalentTabInfo
        local origGPSI = AttuneParser.GetPlayerSpecInfo
        AttuneParser.GetPlayerSpecInfo = function() return { specName = "Неистовство" } end
        _G.PearkProgress = {[101]={active=true}}
        _ReloadPerkData()
        local pr = TalorianTP.serverCtrl:CaptureBuildPreset(1)
        AttuneParser.GetPlayerSpecInfo = origGPSI
        _G.GetTalentTabInfo = origGTTI
        assert(pr and pr.name and pr.name:find("Неистовство", 1, true),
            "31.12: CaptureBuildPreset must resolve real spec name instead of fallback 'Спек 1'! Got: " .. tostring(pr and pr.name))

        -- 31.13: OpenUI single-pass performance (no redundant UpdateDiffButtonCounts double/triple scan)
        ui:Hide()
        local udbcCalls = 0
        local origUDBC = ui.UpdateDiffButtonCounts
        ui.UpdateDiffButtonCounts = function(self, ...)
            udbcCalls = udbcCalls + 1
            return origUDBC(self, ...)
        end
        TalorianTP:OpenUI(1)
        ui.UpdateDiffButtonCounts = origUDBC
        assert(udbcCalls == 1,
            "31.13: OpenUI(1) must run UpdateDiffButtonCounts exactly once (got " .. tostring(udbcCalls) .. ")!")
        ''')

    print("SUITE 31 AUDIT BUGFIXES & SERVER PERF: PASSED (include_talorian=" + str(include_talorian) + ")")


def run_suite_32_auction_autobuy():
    """Suite 32: Native PrimeAH scanner, strict eligibility guards, 2-step verified auto-buy,
    price-spike protection, dedup, kill-switches, and upgraded auction UI."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    for fn in read_toc_lua_files(AP_ROOT, "AttuneParser.toc"):
        lua.execute(open(os.path.join(AP_ROOT, fn), encoding="utf-8").read())

    lua.execute(r'''
    local AP = AttuneParser
    local eng = AP.aucEngine
    assert(eng, "32.0: AP.aucEngine must exist")

    -- Capture outgoing ACMSG_AH_* packets with timestamps
    local sent = {}
    local curMoney = 2000 * 10000 -- 2000 gold
    _G.GetMoney = function() return curMoney end
    _G.UnitClass = function() return "Паладин", "PALADIN" end
    _G.GetItemCount = function() return 0 end
    _G.SendAddonMessage = function(prefix, msg, dist, target)
        table.insert(sent, { p = prefix, m = msg, t = _G.GetTime(), dist = dist, target = target })
    end

    -- Seed test items (Plate/Weapons usable by PALADIN, 50 core stats each so +20% = +10 stats, +50% = +25 stats)
    local testItems = {
        [98101] = { name = "Латный шлем теста", q = 4, ilvl = 232, cls = 4, sub = 4, inv = 1, stats = 100 }, -- new, cheap 50g (+20 stats, 2.5g/stat) -> BUY
        [98102] = { name = "Клинок скачка цены", q = 4, ilvl = 232, cls = 2, sub = 7, inv = 13, stats = 100 }, -- new, 60g on scan, spikes to 900g on ITEMS -> BLOCK
        [98103] = { name = "Кольцо ковки подтв.", q = 4, ilvl = 232, cls = 4, sub = 0, inv = 11, stats = 100 }, -- doneTier=0, srvTier=2 (+30% = +30 stats), 80g -> BUY
        [98104] = { name = "Амулет ковки без пров.", q = 4, ilvl = 232, cls = 4, sub = 0, inv = 2, stats = 100 }, -- doneTier=0, NO srvTier -> BLOCK (unverified_forge)
        [98105] = { name = "Дорогой нагрудник", q = 4, ilvl = 232, cls = 4, sub = 4, inv = 5, stats = 100 }, -- new, 400g (> 250g max) -> BLOCK (over_max_price)
        [98106] = { name = "Свой лот тест", q = 4, ilvl = 232, cls = 4, sub = 4, inv = 8, stats = 100 }, -- own=true -> BLOCK (own)
        [98107] = { name = "Дубль в Банке вещей", q = 4, ilvl = 232, cls = 4, sub = 4, inv = 10, stats = 100 }, -- owned in ItemBank -> BLOCK (owned)
        [98108] = { name = "Лот в ЧС тест", q = 4, ilvl = 232, cls = 4, sub = 4, inv = 6, stats = 100 }, -- blacklisted -> BLOCK (blacklist)
    }
    for eid, meta in pairs(testItems) do
        -- cls|sub|inv|q|ilvl|req|armor|flags(1+4=5)|dmask|pz|allowCls|hp|statStr|name
        AP.Data.Items[eid] = string.format("%d|%d|%d|%d|%d|80|0|5|0|0|-1|0|4:%d|%s",
            meta.cls, meta.sub, meta.inv, meta.q, meta.ilvl, meta.stats, meta.name)
    end
    local origGIS = AP.GetItemStats
    AP.GetItemStats = function(self, eid, sfx)
        local m = testItems[tonumber(eid)]
        if m then return { [4] = m.stats }, m.stats, 0, 0 end
        return origGIS(self, eid, sfx)
    end
    _G.CustomAttuneProgress = function(eid, sfx)
        eid = tonumber(eid)
        if eid == 98103 or eid == 98104 then return 0, nil, 0, 0 end
        return -1, nil, 0, 0
    end
    _G.CustomAttuneAbsorbedTier = function(eid, sfx)
        eid = tonumber(eid)
        if eid == 98103 or eid == 98104 then return 0 end
        return -1
    end
    _G.CustomAttuneItemStatus = function() return 0, false, false, true end

    -- Mark 98107 as owned in ItemBank, 98108 as blacklisted
    AP.serverSync.wh.ib[98107] = 1
    AP.autoSwap = AP.autoSwap or { blacklist = {}, blacklistByEntry = {} }
    AP.autoSwap.blacklist = AP.autoSwap.blacklist or {}
    AP.autoSwap.blacklistByEntry = AP.autoSwap.blacklistByEntry or {}
    AP.autoSwap.blacklist["98108:0"] = true
    AP.autoSwap.blacklist["98108:-1"] = true
    AP.autoSwap.blacklistByEntry[98108] = true

    -- Open mock PrimeAH window with serverOk = true
    _G._LAST_CHAT = nil
    _G.PrimeAuctionHouseFrame = CreateFrame("Frame", "PrimeAuctionHouseFrame")
    _G.PrimeAuctionHouseFrame:Show()
    local mockBrowse = CreateFrame("Frame")
    local mockItemBuy = CreateFrame("Frame")
    mockItemBuy:Hide()
    _G.PrimeAH = { frame = _G.PrimeAuctionHouseFrame, serverOk = true, panels = { browse = mockBrowse, itemBuy = mockItemBuy } }
    AP:SetSetting("showAuctionUI", true)
    AP:SetSetting("aucDocked", true)
    AP:SetSetting("aucFrameOpen", true)
    AP:SetSetting("aucMaxPriceGold", 250)
    AP:SetSetting("aucMaxPerStatGold", 0)
    AP:SetSetting("aucReserveGold", 500)
    AP:SetSetting("aucBuyNew", true)
    AP:SetSetting("aucBuyForge", true)
    AP:SetSetting("aucSkipOwned", true)
    AP:SetSetting("aucSortBy", "gps")
    AP:RefreshAuctionHelper()

    local af = _G.AP_AuctionFrame
    assert(af and af:IsShown() and af.scanBtn and af.buyAllBtn and af.sortBtn and af.maxPriceEB and af.maxGpsEB and af.reserveEB,
        "32.1: AP_AuctionFrame must build all upgraded scan/autobuy controls cleanly!")
    assert(not tostring(_G._LAST_CHAT or ""):find("AucErr", 1, true),
        "32.1b: AP_AuctionFrame must not emit AucErr! got=" .. tostring(_G._LAST_CHAT))

    -- 32.2: Start multi-pass native PrimeAH scan (4 passes + busy retry + ASMSG_AUCTION_FORGE retention)
    assert(AP:StartAuctionScan() == true and eng.state == "SCANNING", "32.2a: StartAuctionScan must enter SCANNING")
    _G._TickAll(0.4)
    assert(#sent == 1 and sent[1].p == "ACMSG_AH_SEARCH", "32.2b: Pass 1 must send ACMSG_AH_SEARCH")
    local seq1 = tonumber(sent[1].m:match("^(%d+)\t"))
    assert(seq1 and seq1 > 900000, "32.2c: Scanner seq must be > 900000 (no PrimeAH collision), got=" .. tostring(seq1))
    assert(sent[1].m:find("\t124\t0\t2:", 1, true), "32.2d: Pass 1 must use qmask=124 and Weapons filter, got=" .. tostring(sent[1].m))

    -- Simulate server "busy" on Pass 1 -> must retry after >= 0.42s
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SE", seq1 .. "\t0\t0\tbusy", "WHISPER", "TestHero")
    _G._TickAll(0.2)
    assert(#sent == 1, "32.2e: Busy retry must wait >= 0.42s before resending!")
    _G._TickAll(0.3)
    assert(#sent == 2 and sent[2].p == "ACMSG_AH_SEARCH", "32.2f: Busy retry must resend Pass 1 after 0.42s")
    local seq1b = tonumber(sent[2].m:match("^(%d+)\t"))
    -- Return 98102 (60g) on Pass 1
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seq1b .. "\t98102\t0\t600000\t1\t0\t4\t80\t232\t2\t0\tКлинок скачка цены", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SE", seq1b .. "\t1\t0\t", "WHISPER", "TestHero")

    -- Pass 2 (2H/Ranged)
    _G._TickAll(0.35)
    assert(#sent == 3 and sent[3].p == "ACMSG_AH_SEARCH", "32.2g: Pass 2 must fire after >= 0.32s")
    local seq2 = tonumber(sent[3].m:match("^(%d+)\t"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SE", seq2 .. "\t0\t0\t", "WHISPER", "TestHero")

    -- Pass 3 (Plate Armor 4:4:-1)
    _G._TickAll(0.35)
    assert(#sent == 4 and sent[4].m:find("4:4:-1", 1, true), "32.2h: Pass 3 must scan Plate 4:4:-1 for PALADIN")
    local seq3 = tonumber(sent[4].m:match("^(%d+)\t"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seq3 .. "\t98101\t0\t500000\t2\t0\t4\t80\t232\t4\t0\tЛатный шлем теста", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seq3 .. "\t98105\t0\t4000000\t1\t0\t4\t80\t232\t4\t0\tДорогой нагрудник", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seq3 .. "\t98106\t0\t100000\t1\t2\t4\t80\t232\t4\t0\tСвой лот тест", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seq3 .. "\t98107\t0\t100000\t1\t0\t4\t80\t232\t4\t0\tДубль в Банке вещей", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seq3 .. "\t98108\t0\t100000\t1\t0\t4\t80\t232\t4\t0\tЛот в ЧС тест", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SE", seq3 .. "\t5\t0\t", "WHISPER", "TestHero")

    -- Pass 4 (Jewelry/Cloaks/Shields + ASMSG_AUCTION_FORGE for 98103 tier 2!)
    _G._TickAll(0.35)
    assert(#sent == 5 and sent[5].m:find("4:0:2", 1, true) and sent[5].m:find("4:1:16", 1, true), "32.2i: Pass 4 must scan Jewelry/Cloaks/Shields (excluding shirts/tabards)")
    local seq4 = tonumber(sent[5].m:match("^(%d+)\t"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AUCTION_FORGE", "98103:800000:1:2", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seq4 .. "\t98103\t0\t800000\t1\t0\t4\t80\t232\t4\t0\tКольцо ковки подтв.", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seq4 .. "\t98104\t0\t300000\t1\t0\t4\t80\t232\t4\t0\tАмулет ковки без пров.", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SE", seq4 .. "\t2\t0\t", "WHISPER", "TestHero")
    assert(eng.state == "IDLE" and eng.hasScan, "32.2j: Scan must finish cleanly in IDLE with hasScan=true")

    -- 32.3: Verify preview eligibility & strict rejection reasons
    local elig, estC, estS = AP:GetAuctionAutoBuyPreview()
    assert(#elig == 3, "32.3a: Exactly 3 items (98101, 98103, 98102) must pass pre-check! got=" .. tostring(#elig))
    -- Epic melee: round(232 * 20%) = 46, so the blade is now first.
    assert(elig[1].itemId == 98102 and elig[2].itemId == 98101 and elig[3].itemId == 98103,
        "32.3b: melee quality floor must affect the price per stat")

    -- Verify every blocked item has the exact expected rejection reason
    local byId = {}
    for _, it in ipairs(AP:GetActiveAuctionCandidates()) do byId[it.itemId] = it end
    local opts = eng.GetAutoBuyOpts()
    local ok4, c4 = AP:EvaluateAuctionAutoBuy(byId[98104], opts); assert(not ok4 and c4 == "unverified_forge", "32.3c: unverified forge blocked, got=" .. tostring(c4))
    local ok5, c5 = AP:EvaluateAuctionAutoBuy(byId[98105], opts); assert(not ok5 and c5 == "over_max_price", "32.3d: over_max_price blocked, got=" .. tostring(c5))
    local ok6, c6 = AP:EvaluateAuctionAutoBuy(byId[98106], opts); assert(not ok6 and c6 == "own", "32.3e: own lot blocked, got=" .. tostring(c6))
    local ok7, c7 = AP:EvaluateAuctionAutoBuy(byId[98107], opts); assert(not ok7 and c7 == "owned", "32.3f: owned in ItemBank blocked, got=" .. tostring(c7))
    local ok8, c8 = AP:EvaluateAuctionAutoBuy(byId[98108], opts); assert(not ok8 and c8 == "blacklist", "32.3g: blacklisted blocked, got=" .. tostring(c8))

    -- Bounds around 60g / 46. Re-evaluate the live price before paying.
    assert(byId[98102].gainNowStats == 46)
    AP:SetSetting("aucMaxPerStatGold", 1.30)
    local okGps, cGps = AP:EvaluateAuctionAutoBuy(byId[98102], eng.GetAutoBuyOpts())
    assert(not okGps and cGps == "over_gps", "32.3h: cap below 60/46 must reject")
    AP:SetSetting("aucMaxPerStatGold", 1.31)
    assert(AP:EvaluateAuctionAutoBuy(byId[98102], eng.GetAutoBuyOpts()))
    AP:SetSetting("aucMaxPerStatGold", 0)

    -- 32.4: Execute 2-step verified auto-buy across all 3 eligible items!
    -- Item 1 (98102): live lot spiked to 900g (> 250g cap) -> MUST NOT send ACMSG_AH_BID!
    -- Item 2 (98101): own cheaper lot (10g, flags=1) MUST be skipped; valid lot id=7001 (50g, flags=0) MUST be bought!
    -- Item 3 (98103): confirmed forge tier 2 lot id=7002 (80g) MUST be bought!
    local prevSent = #sent
    assert(AP:StartAuctionAutoBuy() == true and eng.state == "BUY_FETCH_LOTS", "32.4a: StartAuctionAutoBuy must start queue")

    -- Fetch lots for 98102 -> price SPIKED from 60g to 900g! MUST SKIP without ACMSG_AH_BID!
    _G._TickAll(0.35)
    assert(sent[#sent].p == "ACMSG_AH_ITEMS" and sent[#sent].m:find("\t98102\t", 1, true), "32.4i: Must fetch live lots for 98102")
    local sentBeforeSpike = #sent
    local sL3 = tonumber(sent[#sent].m:match("^(%d+)\t"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT", sL3 .. "\t7003\t1\t0\t8000000\t9000000\t4\t0\t0\t0\t0", "WHISPER", "TestHero") -- 900g trap!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", sL3 .. "\t1", "WHISPER", "TestHero")
    assert(#sent == sentBeforeSpike and eng.boughtCount == 0 and eng.skippedCount == 1,
        "32.4j: price spike must never produce a bid")
    prevSent = #sent

    -- Fetch lots for 98101
    _G._TickAll(0.35)
    assert(#sent == prevSent + 1 and sent[#sent].p == "ACMSG_AH_ITEMS", "32.4b: Must fetch live lots for 98101")
    local sL1 = tonumber(sent[#sent].m:match("^(%d+)\t"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT", sL1 .. "\t7000\t1\t0\t100000\t100000\t4\t1\t0\t0\t0", "WHISPER", "TestHero") -- own=1!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT", sL1 .. "\t7001\t1\t0\t450000\t500000\t4\t0\t0\t0\t0", "WHISPER", "TestHero") -- valid 50g!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", sL1 .. "\t2", "WHISPER", "TestHero")
    assert(eng.state == "BUY_SEND_BID", "32.4c: Must enter BUY_SEND_BID for lot 7001")
    _G._TickAll(0.35)
    assert(sent[#sent].p == "ACMSG_AH_BID" and sent[#sent].m == "7001\t500000",
        "32.4d: Must bid on non-own lot 7001 (50g), not own lot 7000! got=" .. tostring(sent[#sent].m))
    curMoney = curMoney - 500000
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t1\tВы купили предмет.", "WHISPER", "TestHero")
    assert(eng.boughtCount == 1 and eng.spentCopper == 500000 and eng.sessionBought["98101"] == true,
        "32.4e: 98101 purchase must update session stats & dedup map")

    -- Fetch lots for 98103 (forge tier 2 confirmed)
    _G._TickAll(0.35)
    assert(sent[#sent].p == "ACMSG_AH_ITEMS" and sent[#sent].m:find("\t98103\t", 1, true), "32.4f: Must fetch live lots for 98103")
    local sL2 = tonumber(sent[#sent].m:match("^(%d+)\t"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT", sL2 .. "\t7002\t1\t0\t700000\t800000\t4\t0\t0\t0\t0", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", sL2 .. "\t1", "WHISPER", "TestHero")
    _G._TickAll(0.35)
    assert(sent[#sent].p == "ACMSG_AH_BID" and sent[#sent].m == "7002\t800000",
        "32.4g: Must bid on confirmed forge lot 7002 (80g)! got=" .. tostring(sent[#sent].m))
    curMoney = curMoney - 800000
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t1\tВы купили предмет.", "WHISPER", "TestHero")
    assert(eng.boughtCount == 2 and eng.spentCopper == 1300000 and eng.gainedStats == 50,
        "32.4h: 98103 forge purchase must add +30 stats (total 50)")

    _G._TickAll(0.5)
    assert(eng.state == "IDLE" and eng.skippedCount >= 1 and eng.boughtCount == 2,
        "32.4k: Auto-buy must finish IDLE after safely skipping spiked lot")

    -- 32.5: Dedup check (98101 & 98103 must NOT re-enter eligible preview; 98102 synced to 900g > 250g cap -> 0 eligible!)
    local eligAfter = AP:GetAuctionAutoBuyPreview()
    assert(#eligAfter == 0 and byId[98102].buyout == 9000000,
        "32.5a: Already bought 98101/98103 + spiked 98102 (updated to 900g) must leave 0 eligible! got=" .. tostring(#eligAfter) .. " bo=" .. tostring(byId[98102].buyout))
    -- Restore 98102 to 60g to test reserve guard (520g - 60g < 500g reserve -> blocked)
    byId[98102].buyout = 600000
    curMoney = 520 * 10000
    local eligResv = AP:GetAuctionAutoBuyPreview()
    assert(#eligResv == 0, "32.5b: Reserve guard (500g) must block 60g purchase when balance is 520g!")

    -- 32.6: Single-item buy price-spike protection (clicked at 60g, live lot is 65g -> blocked!)
    curMoney = 2000 * 10000
    assert(AP:BuySingleAuctionCandidate(byId[98102]) == true, "32.6a: Single buy must start")
    _G._TickAll(0.35)
    local sSingle = tonumber(sent[#sent].m:match("^(%d+)\t"))
    local sentBeforeSingle = #sent
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT", sSingle .. "\t7004\t1\t0\t600000\t650000\t4\t0\t0\t0\t0", "WHISPER", "TestHero") -- 65g > clicked 60g!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", sSingle .. "\t1", "WHISPER", "TestHero")
    _G._TickAll(0.5)
    assert(#sent == sentBeforeSingle and eng.state == "IDLE",
        "32.6b: Single-click buy must reject lot priced higher than clicked row (65g > 60g)!")

    -- 32.7: Kill-switches: AUCTION_HOUSE_CLOSED and PLAYER_REGEN_DISABLED immediately stop active scan
    assert(AP:StartAuctionScan() == true and eng.state == "SCANNING", "32.7a: Restart scan")
    _G._FireEvent("PLAYER_REGEN_DISABLED")
    assert(eng.state == "IDLE", "32.7b: Entering combat must immediately stop auction engine")
    assert(AP:StartAuctionScan() == true and eng.state == "SCANNING", "32.7c: Restart scan again")
    _G._FireEvent("AUCTION_HOUSE_CLOSED")
    assert(eng.state == "IDLE" and not eng.hasScan and eng.sessionBought["98101"] == true,
        "32.7d: Closing AH must halt engine & clear stale scan, while keeping sessionBought against mailbox double-buy!")

    -- 32.8: Regression checks for v1.3.17 bugfixes:
    -- (a) ASMSG_AUCTION_FORGE fallback key (:1) when PrimeAH Browse qty > 1
    AP.auctionForge["98103:800000:1"] = 2
    local cQty3 = AP:BuildAuctionCandidate(98103, 0, 800000, 3, false, "Кольцо ковки подтв.", 4)
    assert(cQty3 and cQty3.lotTier == 2 and not cQty3.needsForgeCheck,
        "32.8a: BuildAuctionCandidate must match ASMSG_AUCTION_FORGE ':1' key when PrimeAH qty > 1!")

    -- (b) Live price sync on spiked lot (98102 was updated to 900g/65g during 32.4/32.6!)
    assert(byId[98102].buyout == 650000,
        "32.8b: Skipped spiked lot must update cached buyout to live lowest (65g), got=" .. tostring(byId[98102].buyout))

    -- (c) PrimeAH itemBuy auto-switch to ShowBrowse before multi-buy (prevents ib:Load throttle collision)
    local switchedBrowse = false
    _G.PrimeAH.panels.itemBuy:Show()
    _G.PrimeAH.ShowBrowse = function() switchedBrowse = true; _G.PrimeAH.panels.itemBuy:Hide() end
    eng.sessionBought = {}
    eng.hasScan = true
    byId[98101].buyout = 500000
    eng.scanResults = { byId[98101] }
    assert(AP:StartAuctionAutoBuy() == true and switchedBrowse == true,
        "32.8c: Multi-buy must switch PrimeAH from itemBuy back to Browse to avoid OnResult.BID ib:Load() collision!")
    -- (d) ASMSG_AH_IE 'busy' retry on ACMSG_AH_ITEMS
    _G._TickAll(0.35)
    local sBusy = tonumber(sent[#sent].m:match("^(%d+)\t"))
    local nBeforeBusy = #sent
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", sBusy .. "\t0\t0\tbusy", "WHISPER", "TestHero")
    _G._TickAll(0.2)
    assert(#sent == nBeforeBusy and eng.state == "BUY_FETCH_LOTS", "32.8d1: ITEMS busy must wait >= 0.42s")
    _G._TickAll(0.3)
    assert(#sent == nBeforeBusy + 1 and sent[#sent].p == "ACMSG_AH_ITEMS", "32.8d2: ITEMS busy must retry ACMSG_AH_ITEMS")
    AP:StopAuctionEngine("test done", true)

    -- (e) 32-bit SendPrimeMessage fallback to SendAddonMessage when SendServerMessage == nil
    local origSSM32 = _G.SendServerMessage
    _G.SendServerMessage = nil
    local nBefore32 = #sent
    assert(AP:SetAutoAbsorb(true) == true, "32.8e1: SetAutoAbsorb must work on 32-bit client without SendServerMessage!")
    assert(#sent == nBefore32 + 1 and sent[#sent].p == "ACMSG_AUTOABSORB_ON",
        "32.8e2: 32-bit fallback must send ACMSG_AUTOABSORB_ON via SendAddonMessage WHISPER!")
    _G.SendServerMessage = origSSM32
    ''')
    print("SUITE 32 AUCTION SCANNER & AUTO-BUY: PASSED")


def run_suite_33_version_check_and_github(include_talorian=True):
    """Suite 33: Hardened P2P version checking (AP_VER / TTP_VER) with RSA-1024 + SHA-256 signatures,
    anti-spoof bounds, channel whitelist, anti-flood/version-hop auto-mute, anti-CPU-DoS RSA budget,
    self-tamper outbound guard, SavedVariables auto-heal, copyable GitHub links, Yes/No/Skip prompt,
    and combat deferral."""
    import base64
    import hashlib
    import math
    import secrets

    def _is_prime(n, k=20):
        if n < 2:
            return False
        for p in (2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47):
            if n == p:
                return True
            if n % p == 0:
                return False
        d, r = n - 1, 0
        while d % 2 == 0:
            d //= 2
            r += 1
        for _ in range(k):
            a = secrets.randbelow(n - 3) + 2
            x = pow(a, d, n)
            if x in (1, n - 1):
                continue
            for _ in range(r - 1):
                x = pow(x, 2, n)
                if x == n - 1:
                    break
            else:
                return False
        return True

    def _gen_prime(bits):
        while True:
            c = secrets.randbits(bits) | (3 << (bits - 2)) | 1
            if _is_prime(c):
                return c

    # Ephemeral test-only RSA-1024 keypair for synthetic future versions (production key verified separately)
    _e = 65537
    while True:
        _p, _q = _gen_prime(512), _gen_prime(512)
        if _p == _q:
            continue
        _tn = _p * _q
        if _tn.bit_length() != 1024:
            continue
        _phi = (_p - 1) * (_q - 1)
        if math.gcd(_e, _phi) == 1:
            _td = pow(_e, -1, _phi)
            break
    _tn_hex = format(_tn, "0256x")
    _asn1 = bytes.fromhex("3031300d060960864801650304020105000420")

    def _sign_test(prefix, ver):
        dig = hashlib.sha256(f"WOWPRIME-VER-V1|{prefix}|{ver}".encode("utf-8")).digest()
        em = b"\x00\x01" + (b"\xff" * 74) + b"\x00" + _asn1 + dig
        sb = pow(int.from_bytes(em, "big"), _td, _tn).to_bytes(128, "big")
        return base64.urlsafe_b64encode(sb).decode("ascii").rstrip("=")

    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    # Regression guard: simulate WoW 3.3.5a's broken signed-int32 `bit.*` library
    # (clamps values >= 2^31 to -2147483648) to guarantee SHA-256 + RSA-1024 NEVER touches `_G.bit`.
    lua.execute(r'''
    local function wow335_to_i32(x)
        x = tonumber(x) or 0
        if x >= 2147483648 or x < -2147483648 then return -2147483648 end
        return math.floor(x)
    end
    _G.bit = {
        band = function(a, b) return wow335_to_i32(a) + wow335_to_i32(b) end,
        bor  = function(a, b) return wow335_to_i32(a) + wow335_to_i32(b) end,
        bxor = function(a, b) return wow335_to_i32(a) - wow335_to_i32(b) end,
        rshift = function(a, n) return wow335_to_i32(a) end,
        lshift = function(a, n) return wow335_to_i32(a) end,
        bnot = function(a) return -wow335_to_i32(a) end,
    }
    ''')
    for fn in read_toc_lua_files(AP_ROOT, "AttuneParser.toc"):
        lua.execute(open(os.path.join(AP_ROOT, fn), encoding="utf-8").read())
    if include_talorian:
        for fn in read_toc_lua_files(TALORIAN_DIR, "TalorianTP.toc"):
            lua.execute(open(os.path.join(TALORIAN_DIR, fn), encoding="utf-8").read())

    g = lua.globals()
    g._TEST_PUB_HEX = _tn_hex
    g._SIG_AP_160_TEST = _sign_test("AP_VER", "1.6.0")
    g._SIG_AP_161 = _sign_test("AP_VER", "1.6.1")
    g._SIG_AP_162 = _sign_test("AP_VER", "1.6.2")
    g._SIG_AP_163 = _sign_test("AP_VER", "1.6.3")
    g._SIG_AP_999 = _sign_test("AP_VER", "9.9.9")
    g._SIG_TTP_451_TEST = _sign_test("TTP_VER", "4.5.1")
    g._SIG_TTP_452 = _sign_test("TTP_VER", "4.5.2")
    g._SIG_TTP_453 = _sign_test("TTP_VER", "4.5.3")
    g._SIG_TTP_454 = _sign_test("TTP_VER", "4.5.4")

    lua.execute(r'''
    local AP = AttuneParser
    local sentVer = {}
    local inCombat = false
    local mockDay = "2026-12-04"
    local mockNow = 1000
    _G.GetTime = function() return mockNow end
    _G.InCombatLockdown = function() return inCombat end
    _G.IsInGuild = function() return true end
    _G.GetNumPartyMembers = function() return 2 end
    _G.GetNumRaidMembers = function() return 0 end
    _G.SendAddonMessage = function(p, m, ch)
        table.insert(sentVer, { p = p, m = m, ch = ch })
    end
    AP._GetTodayKey = function() return mockDay end

    -- 33.1: Strict semver comparison, sanity caps & plausible jump bounds
    assert(AP:CompareVersions("1.3.19", "1.3.18") == 1, "33.1a: 1.3.19 > 1.3.18")
    assert(AP:CompareVersions("1.4.0", "1.3.99") == 1, "33.1b: 1.4.0 > 1.3.99")
    assert(AP:CompareVersions("1.3.18", "1.3.18") == 0, "33.1c: equal versions")
    assert(AP:CompareVersions("1.3.17", "1.3.18") == -1, "33.1d: older version")
    assert(AP:CompareVersions("999999.0.0", "1.3.18") == 0, "33.1e: reject absurd spoof version")
    assert(AP:CompareVersions("1.6.999999", "1.6.0") == 0, "33.1f: reject 1.6.999999 spoof")
    assert(AP:CompareVersions("bad", "1.3.18") == 0, "33.1g: reject garbage string")
    assert(AP.IsPlausibleUpgrade("1.6.1", "1.6.0") == true, "33.1h: +1 patch plausible")
    assert(AP.IsPlausibleUpgrade("2.0.0", "1.6.0") == true, "33.1i: +1 major plausible")
    assert(AP.IsPlausibleUpgrade("9.9.9", "1.6.0") == false, "33.1j: +8 major jump rejected")
    assert(AP.IsPlausibleUpgrade("1.6.99", "1.6.0") == false, "33.1k: +99 patch jump rejected")
    assert(AP.IsPlausibleUpgrade("01.6.1", "1.6.0") == false, "33.1l: leading-zero spoof rejected")

    -- 33.1m: Production RSA-1024 release signature verifies against real embedded public key!
    assert(AP:IsLocalBuildAuthentic() == true, "33.1m: Production AttuneParser VERSION_SIG must verify!")
    assert(AP.VerifyVersionSignature("AP_VER", AP.VERSION, AP.VERSION_SIG) == true, "33.1n: Direct AP RSA verify")
    assert(AP.VerifyVersionSignature("AP_VER", "1.6.999999", AP.VERSION_SIG) == false, "33.1o: Replayed sig for 1.6.999999 must FAIL")
    assert(AP.VerifyVersionSignature("TTP_VER", AP.VERSION, AP.VERSION_SIG) == false, "33.1p: Cross-addon sig replay must FAIL")

    -- 33.2: Copyable GitHub latest-release + Telegram links in AttuneParser Settings/Info tab + OnChar protection + focus clear
    AP:OpenUI("settings")
    local apGh = _G.AttuneParserGithubLinkEditBox
    assert(apGh and apGh:GetText() == "https://github.com/Soodoqie/AttuneParser/releases/latest",
        "33.2a: AttuneParserGithubLinkEditBox must contain latest release URL! got=" .. tostring(apGh and apGh:GetText()))
    apGh:SetText("tampered")
    if apGh._scripts and apGh._scripts.OnChar then apGh._scripts.OnChar(apGh, "x") end
    assert(apGh:GetText() == "https://github.com/Soodoqie/AttuneParser/releases/latest",
        "33.2b: OnChar must immediately restore exact GitHub latest release URL!")
    local apTg = _G.AttuneParserBugLinkEditBox
    assert(apTg and apTg:GetText() == "https://t.me/sodooqie",
        "33.2c: AttuneParserBugLinkEditBox must contain Telegram URL! got=" .. tostring(apTg and apTg:GetText()))
    apTg:SetText("tampered")
    if apTg._scripts and apTg._scripts.OnChar then apTg._scripts.OnChar(apTg, "x") end
    assert(apTg:GetText() == "https://t.me/sodooqie",
        "33.2d: OnChar must immediately restore exact Telegram URL!")
    apTg:SetFocus()
    AP.serverAttuneLoaded = true
    AP:OpenUI("top")
    assert(apTg:HasFocus() == false, "33.2e: Leaving Settings tab must clear focus on AttuneParserBugLinkEditBox!")

    -- 33.3: SavedVariables auto-heal on PLAYER_LOGIN (wipes poisoned unsigned/absurd lastSeenRemoteVer!)
    AttuneParserDB.lastSeenRemoteVer = "1.6.999999"
    AttuneParserDB.lastSeenRemoteSig = "forged"
    _G._FireEvent("PLAYER_LOGIN")
    assert(AttuneParserDB.lastSeenRemoteVer == nil and AP:GetAvailableUpdateVersion() == nil,
        "33.3a: PLAYER_LOGIN must purge poisoned SavedVariables lastSeenRemoteVer!")

    -- 33.4: Legacy peer Q:1.0.0 gets V:<MY_VERSION> reply; signed R:1.5.0 gets S:<MY_VERSION>:<SIG>; self ignored
    local beforeRep = #sentVer
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "Q:1.0.0", "GUILD", "OldGuildmate")
    assert(#sentVer == beforeRep + 1 and sentVer[#sentVer].p == "AP_VER" and sentVer[#sentVer].m == ("V:" .. AP.VERSION) and sentVer[#sentVer].ch == "GUILD",
        "33.4a: Outdated legacy guild peer Q:1.0.0 must receive V:" .. AP.VERSION .. " reply!")
    -- Cooldown blocks immediate amplification reply
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "Q:1.0.0", "GUILD", "OldGuildmate2")
    assert(#sentVer == beforeRep + 1, "33.4b: REPLY_COOLDOWN must block immediate reply amplification!")
    mockNow = mockNow + 25
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "R:1.5.0:" .. AP.VERSION_SIG, "GUILD", "HardenedOldPeer")
    assert(#sentVer == beforeRep + 2 and sentVer[#sentVer].m == ("S:" .. AP.VERSION .. ":" .. AP.VERSION_SIG),
        "33.4c: Signed R: query from older peer must receive signed S:<ver>:<sig> reply!")
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "V:1.6.1", "GUILD", "TestHero") -- self!
    assert(AP:GetAvailableUpdateVersion() == nil, "33.4d: Self broadcast must be ignored!")

    -- 33.5: ANTI-SPOOF ATTACK SUITE on production AP_VER (every spoof must be rejected!)
    -- 33.5a: 1.6.999999 troll spoof
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "V:1.6.999999", "GUILD", "TrollOne")
    assert(AP:GetAvailableUpdateVersion() == nil and AttuneParserDB.lastSeenRemoteVer == nil,
        "33.5a: 1.6.999999 spoof must be rejected and NEVER touch DB!")
    assert(AP:GetVersionSecurityStats().lastRejectReason == "invalid_ver", "33.5a2: invalid_ver reason")

    -- 33.5b: Exercise a newer release even after a minor version bump.
    local major, minor, patch = AP.VERSION:match("^(%d+)%.(%d+)%.(%d+)$")
    local nextVersion = tonumber(patch) < 99 and (major .. "." .. minor .. "." .. (patch + 1))
        or (major .. "." .. (minor + 1) .. ".0")
    assert(AP.IsPlausibleUpgrade(nextVersion, AP.VERSION), "33.5b: expected a plausible newer version")
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "V:" .. nextVersion, "GUILD", "SneakyTroll")
    assert(AP:GetAvailableUpdateVersion() == nil and AP:GetVersionSecurityStats().lastRejectReason == "unsigned",
        "33.5b: Unsigned newer version must be rejected!")
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "V:" .. nextVersion, "GUILD", "SneakyTroll")
    assert(AP:GetVersionSecurityStats().lastRejectReason == "unsigned_spoof", "33.5b2: 2nd unsigned spoof mutes sender")
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "V:" .. nextVersion, "GUILD", "SneakyTroll")
    assert(AP:GetVersionSecurityStats().lastRejectReason == "sender_muted", "33.5b3: Muted sender dropped in O(1)")

    -- 33.5c: Replayed current signature claimed for the next release -> RSA reject + instant mute
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:" .. nextVersion .. ":" .. AP.VERSION_SIG, "GUILD", "ReplayTroll")
    assert(AP:GetAvailableUpdateVersion() == nil and AP:GetVersionSecurityStats().lastRejectReason == "bad_signature",
        "33.5c: Replayed signature for a different version must fail RSA and mute sender!")

    -- 33.5d: WHISPER channel spoofing blocked immediately
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:" .. nextVersion .. ":" .. AP.VERSION_SIG, "WHISPER", "DalaranSpammer")
    assert(AP:GetVersionSecurityStats().lastRejectReason == "bad_channel", "33.5d: WHISPER must be blocked!")

    -- 33.5e: Version-hopping sender muted immediately
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "Q:1.5.1", "RAID", "Hopper")
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "Q:1.5.2", "RAID", "Hopper")
    assert(AP:GetVersionSecurityStats().lastRejectReason == "version_hop", "33.5e: Version-hopping must mute sender!")

    -- 33.5f: Flood rate-limit (>4 msgs in 30s) mutes sender
    for i = 1, 5 do
        _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "Q:1.5.0", "PARTY", "FloodBot")
    end
    assert(AP:GetVersionSecurityStats().lastRejectReason == "flood", "33.5f: >4 msgs/30s must mute FloodBot!")

    -- 33.5g: Global uncached RSA DoS budget (>4 unique forged sigs from distinct bots in 10s)
    mockNow = mockNow + 50
    local badBase = string.rep("A", 168)
    for b = 1, 6 do
        local fakeSig = badBase .. string.format("%03d", b)
        _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:" .. nextVersion .. ":" .. fakeSig, "GUILD", "BotNet" .. b)
    end
    assert(AP:GetVersionSecurityStats().lastRejectReason == "rsa_rate_limit",
        "33.5g: Multi-bot uncached RSA flood must hit rsa_rate_limit! got=" .. tostring(AP:GetVersionSecurityStats().lastRejectReason))

    -- 33.5h: Self-tamper outbound guard (if user edits AP.VERSION to 1.6.999999 in Lua, client refuses to broadcast!)
    local origVer = AP.VERSION
    AP.VERSION = "1.6.999999"
    assert(AP:IsLocalBuildAuthentic() == false, "33.5h1: Tampered AP.VERSION must fail IsLocalBuildAuthentic!")
    local beforeTamper = #sentVer
    assert(AP:CheckForUpdates(true) == false and #sentVer == beforeTamper,
        "33.5h2: Tampered local client must NOT broadcast anything to guild/raid/party!")
    -- Also test TOC mismatch self-tamper guard even with valid signature
    AP.VERSION = origVer
    _G.GetAddOnMetadata = function(nm, key)
        if nm == "AttuneParser" and key == "Version" then return "1.6.999999" end
        return nil
    end
    assert(AP:IsLocalBuildAuthentic() == false, "33.5h3: TOC/Lua version mismatch must block broadcast!")
    _G.GetAddOnMetadata = function(nm, key)
        if nm == "AttuneParser" and key == "Version" then return origVer end
        if nm == "TalorianTP" and key == "Version" then return TalorianTP and TalorianTP.VERSION or nil end
        return nil
    end
    assert(AP:IsLocalBuildAuthentic() == true, "33.5h4: Restored matching TOC/Lua + valid sig is authentic!")

    -- 33.6: Valid SIGNED update flow using ephemeral test RSA-1024 keypair
    -- (Combat deferral -> Yes/No/Skip -> SavedVariables persistence -> Implausible signed jump still blocked!)
    local testAddon = { VERSION = "1.6.0", VERSION_SIG = _G._SIG_AP_160_TEST, RELEASES_URL = "https://github.com/Soodoqie/AttuneParser/releases/latest" }
    local testDB = {}
    testAddon._GetTodayKey = function() return mockDay end
    AP:CreateVersionChecker({
        addon = testAddon,
        addonName = "AttuneParserTest",
        prefix = "AP_VER",
        title = "AttuneParserTest",
        framePrefix = "APSecTest",
        pubKeyHex = _G._TEST_PUB_HEX,
        getDB = function() return testDB end,
    })
    assert(testAddon:IsLocalBuildAuthentic() == true, "33.6a: Ephemeral test RSA keypair authentic")

    -- Even a cryptographically SIGNED 9.9.9 jump is blocked by Layer 2 jump bounds!
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:9.9.9:" .. _G._SIG_AP_999, "GUILD", "CompromisedKeyJump")
    assert(testAddon:GetAvailableUpdateVersion() == nil and testAddon:GetVersionSecurityStats().lastRejectReason == "implausible_jump",
        "33.6b: Implausible +8 major jump must be rejected even if signed!")

    -- Signed valid 1.6.1 arriving in WHISPER is still blocked by Layer 3 channel whitelist!
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:1.6.1:" .. _G._SIG_AP_161, "WHISPER", "WhisperPeer")
    assert(testAddon:GetAvailableUpdateVersion() == nil, "33.6c: Signed WHISPER must still be blocked!")

    -- Signed valid 1.6.1 arriving on GUILD during combat defers prompt until PLAYER_REGEN_ENABLED
    mockNow = mockNow + 50
    inCombat = true
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:1.6.1:" .. _G._SIG_AP_161, "GUILD", "VerifiedMate1")
    assert(testAddon:GetAvailableUpdateVersion() == "1.6.1", "33.6d: Valid signed 1.6.1 must be accepted!")
    assert(testDB.lastSeenRemoteVer == "1.6.1" and testDB.lastSeenRemoteSig == _G._SIG_AP_161,
        "33.6d2: Valid signed ver+sig persisted in DB")
    assert(not (_G.APSecTestUpdatePromptFrame and _G.APSecTestUpdatePromptFrame:IsShown()),
        "33.6e: Prompt must NOT appear during combat!")
    inCombat = false
    _G._FireEvent("PLAYER_REGEN_ENABLED")
    local pr = _G.APSecTestUpdatePromptFrame
    assert(pr and pr:IsShown(), "33.6f: Deferred update prompt must appear after combat!")

    -- Clicking 'Нет' closes prompt, snoozes today, re-asks next day
    pr.noBtn._scripts.OnClick(pr.noBtn, "LeftButton")
    assert(not pr:IsShown() and testDB.updateDismissDay == "2026-12-04" and testAddon:IsUpdateDismissedToday() == true,
        "33.6g: Clicking No must snooze for today!")
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:1.6.2:" .. _G._SIG_AP_162, "GUILD", "VerifiedMate2")
    assert(not pr:IsShown(), "33.6h: Same-day signed broadcast must NOT re-open after No!")

    mockDay = "2026-12-05"
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:1.6.2:" .. _G._SIG_AP_162, "GUILD", "VerifiedMate3")
    assert(pr:IsShown(), "33.6i: Next-day signed broadcast must re-open prompt!")

    -- Clicking 'Пропустить v1.6.2' permanently ignores 1.6.2 even on future days, until 1.6.3 arrives!
    pr.skipBtn._scripts.OnClick(pr.skipBtn, "LeftButton")
    assert(not pr:IsShown() and testDB.ignoredRemoteVer == "1.6.2" and testAddon:IsUpdateIgnored("1.6.2") == true,
        "33.6j: Clicking Skip must persist ignoredRemoteVer = 1.6.2!")
    mockDay = "2026-12-06"
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:1.6.2:" .. _G._SIG_AP_162, "GUILD", "VerifiedMate4")
    assert(not pr:IsShown(), "33.6k: Ignored v1.6.2 must NOT prompt even on a future day!")

    -- Newer signed 1.6.3 overrides ignored 1.6.2 -> opens prompt -> Yes opens copyable GitHub dialog!
    mockNow = mockNow + 50
    _G._FireEvent("CHAT_MSG_ADDON", "AP_VER", "S:1.6.3:" .. _G._SIG_AP_163, "GUILD", "VerifiedMate5")
    assert(pr:IsShown(), "33.6l: Newer signed v1.6.3 must prompt even when v1.6.2 was skipped!")
    pr.yesBtn._scripts.OnClick(pr.yesBtn, "LeftButton")
    local ld = _G.APSecTestLinkDialogFrame
    assert(not pr:IsShown() and ld and ld:IsShown(), "33.6m: Clicking Yes must open LinkDialog!")
    assert(ld.editBox and ld.editBox:GetText() == "https://github.com/Soodoqie/AttuneParser/releases/latest",
        "33.6n: LinkDialog EditBox must show AttuneParser latest release URL!")
    ld:Hide()
    ''')

    if include_talorian:
        lua.execute(r'''
        local AP = AttuneParser
        local TTP = TalorianTP
        local mockDay = "2026-12-04"
        local mockNow = 2000
        local inCombat = false
        _G.GetTime = function() return mockNow end
        _G.InCombatLockdown = function() return inCombat end
        _G.IsInGuild = function() return true end
        TTP._GetTodayKey = function() return mockDay end

        -- 33.7: Production TalorianTP RSA-1024 authenticity + spoof rejection + Settings link
        assert(TTP:IsLocalBuildAuthentic() == true, "33.7a: Production TalorianTP VERSION_SIG must verify!")
        assert(AP.VerifyVersionSignature("TTP_VER", TTP.VERSION, TTP.VERSION_SIG) == true, "33.7b: Direct TTP RSA verify")
        assert(AP.VerifyVersionSignature("AP_VER", TTP.VERSION, TTP.VERSION_SIG) == false, "33.7c: TTP sig must NOT work for AP_VER")

        _G._FireEvent("CHAT_MSG_ADDON", "TTP_VER", "V:4.5.999999", "GUILD", "TtpSpoofer")
        assert(TTP:GetAvailableUpdateVersion() == nil and TalorianTP_DB.lastSeenRemoteVer == nil,
            "33.7d: TTP 4.5.999999 spoof must be blocked!")
        _G._FireEvent("CHAT_MSG_ADDON", "TTP_VER", "V:4.5.9", "GUILD", "TtpUnsigned")
        assert(TTP:GetAvailableUpdateVersion() == nil, "33.7e: TTP unsigned V:4.5.9 must be blocked!")

        TTP:OpenUI(4)
        local tGh = _G.TalorianGithubLinkEditBox
        assert(tGh and tGh:GetText() == "https://github.com/Soodoqie/TalorianTP/releases/latest",
            "33.7f: TalorianGithubLinkEditBox must contain TalorianTP latest release URL! got=" .. tostring(tGh and tGh:GetText()))
        tGh:SetFocus()
        TTP:OpenUI(1)
        assert(tGh:HasFocus() == false, "33.7g: Leaving Tab 4 must clear focus on TalorianGithubLinkEditBox!")

        -- 33.8: Signed TalorianTP update flow with ephemeral test keypair
        local ttpTest = { VERSION = "4.5.1", VERSION_SIG = _G._SIG_TTP_451_TEST, RELEASES_URL = "https://github.com/Soodoqie/TalorianTP/releases/latest" }
        local ttpTestDB = {}
        ttpTest._GetTodayKey = function() return mockDay end
        AP:CreateVersionChecker({
            addon = ttpTest,
            addonName = "TalorianTPTest",
            prefix = "TTP_VER",
            title = "TalorianTP",
            framePrefix = "TtpSecTest",
            pubKeyHex = _G._TEST_PUB_HEX,
            getDB = function() return ttpTestDB end,
        })
        _G._FireEvent("CHAT_MSG_ADDON", "TTP_VER", "S:4.5.2:" .. _G._SIG_TTP_452, "GUILD", "GuildLead1")
        local tpr = _G.TtpSecTestUpdatePromptFrame
        assert(tpr and tpr:IsShown(), "33.8a: TtpSecTestUpdatePromptFrame must open on signed TTP_VER!")
        tpr.noBtn._scripts.OnClick(tpr.noBtn, "LeftButton")
        assert(not tpr:IsShown() and ttpTestDB.updateDismissDay == "2026-12-04",
            "33.8b: Clicking No in TalorianTP must close prompt and save today's date!")
        _G._FireEvent("CHAT_MSG_ADDON", "TTP_VER", "S:4.5.3:" .. _G._SIG_TTP_453, "GUILD", "GuildLead2")
        assert(not tpr:IsShown(), "33.8c: Same-day signed TalorianTP broadcast must NOT re-prompt!")

        mockDay = "2026-12-05"
        _G._FireEvent("CHAT_MSG_ADDON", "TTP_VER", "S:4.5.3:" .. _G._SIG_TTP_453, "GUILD", "GuildLead3")
        assert(tpr:IsShown(), "33.8d: Next-day signed TalorianTP broadcast must prompt again!")
        tpr.yesBtn._scripts.OnClick(tpr.yesBtn, "LeftButton")
        local tld = _G.TtpSecTestLinkDialogFrame
        assert(not tpr:IsShown() and tld and tld:IsShown(), "33.8e: Clicking Yes must open Talorian link dialog!")
        assert(tld.editBox and tld.editBox:GetText() == "https://github.com/Soodoqie/TalorianTP/releases/latest",
            "33.8f: Talorian link dialog EditBox must hold TalorianTP latest release URL!")
        tld:Hide()
        ''')

    print("SUITE 33 VERSION CHECK & GITHUB LINK: PASSED (include_talorian=" + str(include_talorian) + ")")


def run_suite_34_companions_morkel_xp(include_talorian=True):
    """Suite 34: TalorianTP Retinue-aware anti-spam summon + Kladbosha auto-summon,
    AttuneParser ASMSG_MORKEL_* live/cached upgrade cost totals in Sets tab,
    and Attunement XP stacking + worldLocked80 clarity."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    for fn in read_toc_lua_files(AP_ROOT, "AttuneParser.toc"):
        lua.execute(open(os.path.join(AP_ROOT, fn), encoding="utf-8").read())
    if include_talorian:
        for fn in read_toc_lua_files(TALORIAN_DIR, "TalorianTP.toc"):
            lua.execute(open(os.path.join(TALORIAN_DIR, fn), encoding="utf-8").read())

    lua.execute(r'''
    local AP = AttuneParser
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")

    -- 34.1: Attunement XP formula & Saturday + Elixir + Guild (+25%) exact 1.5x ratio
    local hasElixirMock = false
    _G.UnitAura = function(unit, idx)
        if unit ~= "player" then return nil end
        if idx == 1 then return "Дар Субботы", nil, "ic_sat", nil, nil, nil, nil, nil, nil, nil, 900206 end
        if idx == 2 and hasElixirMock then return "Эликсир поглощения предметов", nil, "ic_el", nil, nil, nil, nil, nil, nil, nil, 900210 end
        return nil
    end
    _G.IsInGuild = function() return true end
    -- ASMSG_LILY_WHERE v2: f[12]=3 worldLocked80 items, f[18]=gift:1,elixir:0,guild:25
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_LILY_WHERE",
        "16\t12\t75\t450\tw2\t16\t50094\t60\t1200\t1200\t3600\t3\t8\t10,0,0,0,0,0\t200\t100\t10,20,30,40\t1,0,25\t1\t100\t500",
        "WHISPER", UnitName("player"))
    assert(AP.worldLocked80 == true and AP.worldLocked80Count == 3,
        "34.1a: ASMSG_LILY_WHERE must store worldLocked80Count=3! got=" .. tostring(AP.worldLocked80Count))
    local eqSatOnly = AP:GetEquippedAttuneProgress()
    assert(math.abs((eqSatOnly.xpMult or 0) - 2.50) < 0.001,
        "34.1b: Saturday + 25% guild must give x2.50! got=" .. tostring(eqSatOnly.xpMult))
    hasElixirMock = true
    local eqSatElix = AP:GetEquippedAttuneProgress()
    assert(math.abs((eqSatElix.xpMult or 0) - 3.75) < 0.001,
        "34.1c: Saturday + Elixir + 25% guild must give x3.75 (exact 1.5x ratio)! got=" .. tostring(eqSatElix.xpMult))

    -- 34.2: Overview Card 2 uses +100% additive notation & worldLocked80 warning; Card 3 has NO cryptic 'Огран. 80:'
    AP:OpenUI("summary")
    local sp = AttuneParserFrame.tabPanels.summary
    local c2Txt = sp._c2 and sp._c2.body and sp._c2.body:GetText() or ""
    local c3Txt = sp._c3 and sp._c3.body and sp._c3.body:GetText() or ""
    assert(c2Txt:find("Дар Субботы +100%", 1, true) and c2Txt:find("Эликсир поглощения +100%", 1, true),
        "34.2a: Card 2 must clarify additive +100% notation! got=" .. c2Txt)
    assert(not c3Txt:find("Огран. 80", 1, true),
        "34.2b: Card 3 must NOT show confusing 'Огран. 80' next to Доп. уровень! got=" .. c3Txt)

    -- 34.3: Mor'Kel ASMSG_MORKEL_SET live listener, per-item overrides, per-set & grand-total cost calculation
    AttuneParserDB.morkelCostCache = nil
    local pClass = select(2, UnitClass("player"))
    local sampleSet = nil
    for _, s in ipairs(AP.MORKEL_SETS or {}) do
        if s.cls == pClass and s.tier == "T10" then sampleSet = s; break end
    end
    assert(sampleSet and #sampleSet.items >= 5, "34.3a: Must find a T10 set for test hero class")
    -- At ilvl 251: three large and two small slots, plus all three upgrades.
    AP.isHardmode = true
    local prog = AP:GetMorKelSetsProgress({tierFilter="T10", classFilter="HERO"})
    local g1
    for _, g in ipairs(prog.groups) do
        if g.setId == sampleSet.id and g.grade == 1 then g1 = g; break end
    end
    local cost = g1.morkelCost
    assert(cost.complete and cost.totalSteps == 20 and cost.totals[49426] == 3280 and cost.totals[70000] == 550,
        "34.3e: ilvl 251 full price mismatch " .. tostring(cost.totalSteps) .. " " .. tostring(cost.totals[49426]))
    local eid = g1.items[1].eid
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_MORKEL_OPEN", "1", "WHISPER", UnitName("player"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_MORKEL_SET",
        "0\t"..sampleSet.id.."\tTest\tT10\t1:"..eid..":-1:0:0:49426,777", "WHISPER", UnitName("player"))
    local updated = AP:GetMorKelSetsProgress({tierFilter="T10", classFilter="HERO"})
    for _, g in ipairs(updated.groups) do
        if g.key == g1.key then
            local diff = g.morkelCost.totals[49426] - 3280
            assert(diff==777-60 or diff==777-95, "34.3b: price leaked to another item")
        end
    end
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_MORKEL_OPEN", "1", "WHISPER", UnitName("player"))

    -- Verify Sets UI renders Morkel total cost in rCost and footer
    AP:OpenUI("sets")
    local stTab = AttuneParserFrame.tabPanels.sets
    stTab.tierFilter = "T10"
    stTab.selectedKey = g1.key
    stTab.RefreshData()
    local rCostTxt = stTab.rCost and stTab.rCost:GetText() or ""
    local footTxt = stTab.foot and stTab.foot:GetText() or ""
    assert(rCostTxt:find("3280", 1, true) and rCostTxt:find("550", 1, true),
        "34.3f: Sets tab rCost must display Morkel set total (3280 / 550)! got=" .. rCostTxt)
    assert(footTxt:find("Итого Мор'Кел", 1, true),
        "34.3g: Sets tab footer must display grand total Morkel cost! got=" .. footTxt)
    ''')

    if include_talorian:
        lua.execute(r'''
        local TTP = TalorianTP
        _G._FireEvent("ADDON_LOADED", "TalorianTP")
        _G._FireEvent("PLAYER_LOGIN")

        local callLog = {}
        local fakeNow = 100.0
        local gcdActive = false
        _G.GetTime = function() return fakeNow end
        _G.InCombatLockdown = function() return false end
        _G.UnitAffectingCombat = function() return false end
        _G.IsMounted = function() return false end
        _G.IsStealthed = function() return false end
        _G.UnitInVehicle = function() return false end
        _G.UnitUsingVehicle = function() return false end
        _G.UnitOnTaxi = function() return false end
        _G.UnitIsDeadOrGhost = function() return false end
        _G.UnitCastingInfo = function() return nil end
        _G.UnitChannelInfo = function() return nil end
        _G.IsInInstance = function() return true, "raid" end
        _G.GetNumCompanions = function(t) return (t == "CRITTER") and 2 or 0 end
        _G.GetCompanionInfo = function(t, idx)
            if t ~= "CRITTER" then return nil end
            -- Simulate WoW Prime Retinue quirk: isCurrent == nil even though Talorian is out!
            if idx == 1 then return 500031, "Талориан", 91200, "ic_tal", nil end
            if idx == 2 then return 512001, "Кладбоша", 92026, "ic_kl", nil end
        end
        _G.GetCompanionCooldown = function() return 0, 0, 1 end
        _G.GetSpellCooldown = function(sid)
            if gcdActive and (sid == 61304 or sid == 91200 or sid == 92026) then
                return fakeNow - 0.2, 1.5, 1
            end
            return 0, 0, 1
        end
        _G.CallCompanion = function(t, idx)
            table.insert(callLog, { t = t, idx = idx, at = fakeNow })
        end

        -- 34.4: Server ASMSG_PRIMERET says Talorian near=1, Kladbosha near=0, resummon=1, knownTal=1, knownKl=1
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PRIMERET", "4\t1\t0\t2\t1\t0\t1\t1\t0\t1\t1", "WHISPER", UnitName("player"))
        assert(TTP.IsTalorianSummoned() == true, "34.4a: IsTalorianSummoned must trust ASMSG_PRIMERET near[2]==1 even when Blizzard isCurrent is nil!")
        assert(TTP.IsKladboshaSummoned() == false, "34.4b: IsKladboshaSummoned must report false when ASMSG_PRIMERET near[3]==0!")

        -- 34.5: PLAYER_REGEN_ENABLED must NOT call CallCompanion synchronously (no combat-exit GCD spam!)
        callLog = {}
        _G._FireEvent("PLAYER_REGEN_ENABLED")
        assert(#callLog == 0, "34.5a: PLAYER_REGEN_ENABLED must never fire synchronous CallCompanion! got=" .. tostring(#callLog))
        assert(TTP.SummonKladboshaIfNeeded(true) == false and #callLog == 0,
            "34.5b: Combat defer must hold auto-summon for 1.8s after combat ends!")

        -- 34.6: GCD active blocks Kladbosha auto-summon even after defer expires
        fakeNow = 120.0
        gcdActive = true
        assert(TTP.SummonKladboshaIfNeeded(true) == false and #callLog == 0,
            "34.6: Active GCD (61304) must block CallCompanion to prevent 'Способность пока недоступна.'!")

        -- 34.7: Once GCD is clear, Talorian stays silent (already near[2]==1) and Kladbosha (idx 2, spell 92026) summons ONCE!
        gcdActive = false
        assert(TalorianTP_SummonIfNeeded(true) == true and #callLog == 0,
            "34.7a: Already-summoned Talorian must trigger 0 CallCompanion calls!")
        assert(TTP.SummonKladboshaIfNeeded(true) == true and #callLog == 1 and callLog[1].idx == 2,
            "34.7b: Kladbosha auto-summon must call CallCompanion('CRITTER', 2) cleanly! got=" .. tostring(#callLog))

        -- 34.8: Immediate retry is blocked by 6s cooldown; UI_ERROR_MESSAGE triggers 15s error backoff
        assert(TTP.SummonKladboshaIfNeeded(true) == false and #callLog == 1,
            "34.8a: 6s cooldown must block immediate second Kladbosha call!")
        fakeNow = 120.2
        _G._FireEvent("UI_ERROR_MESSAGE", "Способность пока недоступна.")
        fakeNow = 128.0
        assert(TTP.SummonKladboshaIfNeeded(true) == false and #callLog == 1,
            "34.8b: 15s UI_ERROR_MESSAGE backoff must suppress retries until t >= 135.2!")

        -- 34.9: After server confirms near[3]==1, IsKladboshaSummoned() returns true and 0 calls happen even after backoff expires
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PRIMERET", "4\t1\t0\t2\t1\t0\t1\t1\t1\t1\t1", "WHISPER", UnitName("player"))
        fakeNow = 150.0
        assert(TTP.IsKladboshaSummoned() == true, "34.9a: ASMSG_PRIMERET near[3]==1 must mark Kladbosha summoned!")
        assert(TTP.SummonKladboshaIfNeeded(true) == true and #callLog == 1,
            "34.9b: Summoned Kladbosha must trigger 0 CallCompanion calls!")

        -- 34.10: Raid-mark diamond toggle (Settings checkbox + SetAutoMarkDiamond + /ttp mark off clears existing mark 3!)
        local curMark = 3
        local markHistory = {}
        _G.UnitExists = function(u) return (u == "target" or u == "npc") end
        _G.UnitIsPlayer = function() return false end
        _G.UnitName = function(u)
            if u == "player" then return "TestHero" end
            if u == "target" or u == "npc" then return "Талориан" end
            return nil
        end
        _G.UnitGUID = function(u)
            if u == "target" or u == "npc" then return "0xF1300007A1200001" end
            return "0x0000000000000001"
        end
        _G.GetRaidTargetIndex = function(u) return (u == "target" or u == "npc") and curMark or nil end
        _G.SetRaidTarget = function(u, idx)
            if u == "target" or u == "npc" then
                curMark = idx
                table.insert(markHistory, idx)
            end
        end
        -- Disable diamond -> immediately clears mark 3 -> 0, and CheckAndMarkTalorian does NOT re-apply it
        TTP:SetAutoMarkDiamond(false, true)
        assert(TalorianTP_DB.autoMarkDiamond == false and curMark == 0,
            "34.10a: SetAutoMarkDiamond(false) must immediately clear diamond mark 3 -> 0! curMark=" .. tostring(curMark))
        _G.CheckAndMarkTalorian(false)
        assert(curMark == 0, "34.10b: CheckAndMarkTalorian must NOT put diamond back when autoMarkDiamond == false!")
        -- Re-enable via slash /ttp mark on -> marks with 3 again
        SlashCmdList.TALORIANTP("mark on")
        assert(TalorianTP_DB.autoMarkDiamond == true and curMark == 3,
            "34.10c: /ttp mark on must re-enable and mark Talorian with 3!")
        SlashCmdList.TALORIANTP("nomark")
        assert(TalorianTP_DB.autoMarkDiamond == false and curMark == 0,
            "34.10d: /ttp nomark must disable and clear mark!")
        TTP:SetAutoMarkDiamond(true, true)

        -- 34.11: Buffer mode auto-cast (ACMSG_TALORIAN "buff") + ModeBar quick AutoBuff button + Gossip bypass + fallbacks
        local sentTal = {}
        _G.SendServerMessage = function(p, m)
            table.insert(sentTal, { p = p, m = m, ch = "SERVER" })
        end
        _G.SendAddonMessage = function(p, m, ch, tgt)
            table.insert(sentTal, { p = p, m = m, ch = ch, tgt = tgt })
        end
        -- Sync server buff state: mask=7 (3 buffs selected), auto=1
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_TALORIAN_STATE", "7\t1", "WHISPER", "TestHero")
        assert(TTP.serverCtrl and TTP.serverCtrl.tal.loaded and TTP.serverCtrl.tal.mask == 7 and TTP.serverCtrl.tal.auto == true,
            "34.11a: ServerHub must track ASMSG_TALORIAN_STATE mask=7 auto=1!")

        -- Choosing Buffer mode immediately sends ACMSG_TALORIAN "buff" (no manual gossip window required!)
        sentTal = {}
        fakeNow = 200.0
        _G.IsShiftKeyDown = function() return false end
        TalorianTP_SetMode("buffer")
        local gotBuff = false
        for _, s in ipairs(sentTal) do
            if s.p == "ACMSG_TALORIAN" and s.m == "buff" then gotBuff = true end
        end
        assert(gotBuff, "34.11b: Selecting mode 'buffer' with bufferAutoCast=true must send ACMSG_TALORIAN 'buff'!")

        -- Gossip in buffer mode with bufferAutoCast=true casts buffs & closes gossip instead of opening manual menu!
        local gossipSelected = nil
        local gossipClosed = 0
        _G.GetGossipOptions = function() return "Телепорт", "gossip", "Баффер", "gossip", "Банк", "gossip" end
        _G.SelectGossipOption = function(idx) gossipSelected = idx end
        _G.CloseGossip = function() gossipClosed = gossipClosed + 1 end
        sentTal = {}
        fakeNow = 205.0
        _G._FireEvent("GOSSIP_SHOW")
        assert(gossipClosed == 1 and gossipSelected == nil,
            "34.11c: Buffer GOSSIP_SHOW with bufferAutoCast=true must send 'buff' and CloseGossip() instead of opening picker!")
        assert(#sentTal >= 1 and sentTal[1].p == "ACMSG_TALORIAN" and sentTal[1].m == "buff",
            "34.11c2: Buffer GOSSIP_SHOW must send ACMSG_TALORIAN 'buff'!")

        -- When player has 0 buffs selected (mask==0), fall back to opening the gossip buff menu so they can pick!
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_TALORIAN_STATE", "0\t1", "WHISPER", "TestHero")
        gossipSelected = nil; gossipClosed = 0; sentTal = {}
        fakeNow = 210.0
        _G._FireEvent("GOSSIP_SHOW")
        assert(gossipSelected == 2 and gossipClosed == 0,
            "34.11d: With mask==0 (no buffs chosen), GOSSIP_SHOW must fall back to opening Buffer gossip menu!")

        -- When bufferAutoCast==false, even with mask=7, GOSSIP_SHOW opens classic Buffer gossip menu!
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_TALORIAN_STATE", "7\t1", "WHISPER", "TestHero")
        TTP:SetBufferAutoCast(false, true)
        gossipSelected = nil; gossipClosed = 0; sentTal = {}
        fakeNow = 215.0
        _G._FireEvent("GOSSIP_SHOW")
        assert(gossipSelected == 2 and gossipClosed == 0,
            "34.11e: With bufferAutoCast==false, GOSSIP_SHOW must open classic Buffer menu!")
        TTP:SetBufferAutoCast(true, true)

        -- ModeBar dedicated quick AutoBuff button: LeftClick casts buffs without changing teleport mode; RightClick toggles server auto!
        TTP:OpenUI(1)
        TalorianTP_DB.mode = "teleport"
        local ab = _G.TalorianQuickAutoBuffBtn
        assert(ab and ab._scripts and ab._scripts.OnClick, "34.11f: TalorianQuickAutoBuffBtn must exist in ModeBar!")
        sentTal = {}
        fakeNow = 220.0
        ab._scripts.OnClick(ab, "LeftButton")
        assert(TalorianTP_DB.mode == "teleport", "34.11g: Quick AutoBuff LeftClick must NOT switch away from teleport mode!")
        assert(#sentTal >= 1 and sentTal[1].p == "ACMSG_TALORIAN" and sentTal[1].m == "buff",
            "34.11g2: Quick AutoBuff LeftClick must send ACMSG_TALORIAN 'buff'!")
        sentTal = {}
        ab._scripts.OnClick(ab, "RightButton")
        assert(#sentTal >= 1 and sentTal[1].p == "ACMSG_TALORIAN" and sentTal[1].m == "auto:0",
            "34.11h: Quick AutoBuff RightClick must toggle server auto-buff (auto:0)!")
        TTP:CloseUI()
        ''')

    print("SUITE 34 COMPANION ANTI-SPAM, MORKEL COST & XP: PASSED (include_talorian=" + str(include_talorian) + ")")


def run_suite_35_valdris_refund_and_ah_suffixes():
    """Suite 35:
    (1) Valdris auto-upgrade skips items with an active vendor refund timer (tooltip & server status==26)
        and automatically unlocks them once the timer disappears.
    (2) Auction House scanner & auto-buy properly parse, price, warm, deduplicate, and buy
        green random-suffix items (positive ItemRandomProperties AND negative ItemRandomSuffix like
        'со знаком духа' / 'с меткой победителя')."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    for fn in read_toc_lua_files(AP_ROOT, "AttuneParser.toc"):
        lua.execute(open(os.path.join(AP_ROOT, fn), encoding="utf-8").read())

    lua.execute(r'''
    local AP = AttuneParser
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")

    -- =========================================================================
    -- PART A: Valdris vendor refund timer check (tooltip + status 26 + expiry)
    -- =========================================================================
    local fakeNow = 500.0
    _G.GetTime = function() return fakeNow end
    _G.InCombatLockdown = function() return false end
    _G.UnitAffectingCombat = function() return false end
    _G.UnitIsDeadOrGhost = function() return false end

    local refundActive = true
    local bagItems = {
        [1] = { eid = 40684, link = "|cffa335ee|Hitem:40684:0:0:0:0:0:0:0|h[Солнечные часы изгнанника]|h|r", name = "Солнечные часы изгнанника" },
        [2] = { eid = 40685, link = "|cffa335ee|Hitem:40685:0:0:0:0:0:0:0|h[Обычный тринкет без возврата]|h|r", name = "Обычный тринкет без возврата" },
    }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 2 or 0 end
    _G.GetContainerItemLink = function(b, s)
        if b == 0 and bagItems[s] then return bagItems[s].link end
        return nil
    end
    _G.GetContainerItemInfo = function(b, s)
        if b == 0 and bagItems[s] then return "ic_trinket", 1, false, 4, false, false, bagItems[s].link end
        return nil
    end
    _G.GetItemInfo = function(q)
        local eid = tonumber(tostring(q or ""):match("item:(%d+)")) or tonumber(q)
        if eid == 40684 then return "Солнечные часы изгнанника", bagItems[1].link, 4, 200, 80, "Доспехи", "Разное", 1, "INVTYPE_TRINKET", "ic_t1" end
        if eid == 40685 then return "Обычный тринкет без возврата", bagItems[2].link, 4, 200, 80, "Доспехи", "Разное", 1, "INVTYPE_TRINKET", "ic_t2" end
        return nil
    end
    _G.CustomAttuneItemStatus = function(eid, tier, sfx)
        if eid == 40684 or eid == 40685 then
            return (tier == 0), false, nil, true
        end
        return false, false, nil, false
    end

    -- Hook refund tooltip SetBagItem on the created AP_ValdrisRefundScanTip
    local origCreateFrame = _G.CreateFrame
    _G.CreateFrame = function(ft, nm, parent, tmpl)
        local fr = origCreateFrame(ft, nm, parent, tmpl)
        if nm == "AP_ValdrisRefundScanTip" then
            fr.SetBagItem = function(self, bag, slot)
                self.lines = {}
                if bag == 0 and slot == 1 and refundActive then
                    self.lines = {
                        "Солнечные часы изгнанника",
                        "Предмет можно вернуть торговцу в течение 39 мин и получить |cffff333350%|r от его стоимости. Токены возврату не подлежат.",
                        "Поглощен: 100%",
                    }
                else
                    self.lines = { "Обычный предмет", "Поглощен: 100%" }
                end
            end
            fr.NumLines = function(self) return #(self.lines or {}) end
        end
        return fr
    end

    -- 35.1: Item 40684 (39 min refund timer) MUST be excluded from GetValdrisCandidates & marked in Picker
    local isRef1, remSec1, lbl1 = AP:GetItemRefundRemaining(0, 1, nil, bagItems[1].link, 40684)
    assert(isRef1 == true and remSec1 == 39 * 60 and lbl1 == "39м",
        "35.1a: Refund scanner must detect 39 min vendor refund timer! got=" .. tostring(isRef1) .. "," .. tostring(remSec1) .. "," .. tostring(lbl1))
    local cands1, total1 = AP:GetValdrisCandidates(3)
    assert(#cands1 == 1 and total1 == 1 and cands1[1].eid == 40685,
        "35.1b: Valdris auto-upgrade candidates must exclude refundable item 40684 and keep 40685! got=" .. tostring(#cands1) .. " first=" .. tostring(cands1[1] and cands1[1].eid))
    local pickItems = AP:GetValdrisPickerItems("bags")
    local p40684 = nil
    for _, it in ipairs(pickItems) do if it.eid == 40684 then p40684 = it; break end end
    assert(p40684 and p40684.statusKey == "refund_timer" and p40684.statusTag:find("39м", 1, true),
        "35.1c: Valdris picker must show 'Возврат (39м)' tag for refundable item! got=" .. tostring(p40684 and p40684.statusTag))

    -- 35.2: Manual PickBagItemForValdris must also reject refundable item
    _G.ItemProgressFrame = origCreateFrame("Frame", "ItemProgressFrame", UIParent)
    _G.ItemProgressFrame:Show()
    local okPick, errPick = AP:PickBagItemForValdris(0, 1)
    assert(okPick == false and tostring(errPick):find("возврат", 1, true),
        "35.2: PickBagItemForValdris must block refundable item with clear message! got=" .. tostring(errPick))

    -- 35.3: Once refund timer expires on tooltip (and cache check window passes), 40684 unlocks automatically!
    refundActive = false
    fakeNow = fakeNow + 20.0
    local isRef2 = AP:GetItemRefundRemaining(0, 1, nil, bagItems[1].link, 40684)
    assert(isRef2 == false, "35.3a: Expired refund timer must automatically unlock item!")
    local cands2, total2 = AP:GetValdrisCandidates(3)
    assert(#cands2 == 2 and total2 == 2,
        "35.3b: Both 40684 and 40685 must become eligible once refund timer expires! got=" .. tostring(#cands2))

    -- 35.4: Server status == 26 (ASMSG_IPROG_INFO) must skip item temporarily without saving to permanent valdrisKnownSkip
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:1:777:40684:0:0:1:0:26", "WHISPER", UnitName("player"))
    assert(not (AttuneParserDB.valdrisKnownSkip and AttuneParserDB.valdrisKnownSkip[40684]),
        "35.4a: status==26 is temporary and must NOT be saved in permanent valdrisKnownSkip!")
    local isRefSrv = AP:GetItemRefundRemaining(0, 1, nil, bagItems[1].link, 40684)
    assert(isRefSrv == true, "35.4b: status==26 from server must mark slot temporarily refund-blocked!")
    _G.ItemProgressFrame:Hide()
    _G.CreateFrame = origCreateFrame

    -- =========================================================================
    -- PART B: Auction House green random-suffix items (positive & negative randProp)
    -- =========================================================================
    local cachedGreens = {}
    local warmRequested = {}
    local sentAH = {}
    _G.UnitClass = function() return "Паладин", "PALADIN" end
    _G.GetMoney = function() return 5000 * 10000 end -- 5000g
    _G.SendAddonMessage = function(p, m, ch)
        table.insert(sentAH, { p = p, m = m, ch = ch })
    end
    _G.PrimeAuctionHouseFrame = origCreateFrame("Frame", "PrimeAuctionHouseFrame", UIParent)
    _G.PrimeAuctionHouseFrame:Show()
    _G.PrimeAH = {
        serverOk = true,
        frame = _G.PrimeAuctionHouseFrame,
        panels = {},
        CacheItem = function(entry)
            warmRequested[entry] = true
            cachedGreens[entry] = true
        end,
    }
    -- Simulate real 3.3.5a client behavior:
    --   Item 99501 (randProp = +601 "со знаком духа"): uncached initially -> warms -> returns stats!
    --   Item 99502 (randProp = -39  "с меткой победителя"): negative ItemRandomSuffix!
    --     GetItemStats returns 0 if uniqueId == 0, and real stats (>0) ONLY when uniqueId > 0!
    --   Also pre-populate a poisoned 0-stat entry in AttuneParserDB.seenSuffixes[99502][-39] to test auto-repair!
    AttuneParserDB.seenSuffixes = AttuneParserDB.seenSuffixes or {}
    AttuneParserDB.seenSuffixes[99502] = { [-39] = { stats = {}, coreSum = 0 } }
    cachedGreens[99502] = true -- already cached, negative randProp
    cachedGreens[99501] = false -- NOT cached during initial scan!

    _G.GetItemInfo = function(q)
        local s = tostring(q or "")
        local eid = tonumber(s:match("item:(%d+)")) or tonumber(q)
        local rp = tonumber(s:match("item:%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:(%-?%d+)")) or 0
        if eid == 99501 and cachedGreens[99501] then
            local nm = (rp == 601) and "Латы рыцаря со знаком духа" or "Латы рыцаря"
            return nm, "|cff1eff00|H" .. (s:find("item:", 1, true) and s or ("item:99501:0:0:0:0:0:" .. rp .. ":0")) .. "|h[" .. nm .. "]|h|r",
                2, 65, 60, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "ic_green1"
        end
        if eid == 99502 and cachedGreens[99502] then
            local nm = (rp == -39) and "Кираса стража с меткой победителя"
                or ((rp == -40) and "Кираса стража с меткой медведя" or "Кираса стража")
            return nm, "|cff1eff00|H" .. (s:find("item:", 1, true) and s or ("item:99502:0:0:0:0:0:" .. rp .. ":0")) .. "|h[" .. nm .. "]|h|r",
                2, 162, 72, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "ic_green2"
        end
        return nil
    end
    _G.GetItemStats = function(link)
        local s = tostring(link or "")
        local eid = tonumber(s:match("item:(%d+)")) or 0
        local rp = tonumber(s:match("item:%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:(%-?%d+)")) or 0
        local uid = tonumber(s:match("item:%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d+:(%-?%d+)")) or 0
        if eid == 99501 and rp == 601 and cachedGreens[99501] then
            return { ITEM_MOD_SPIRIT_SHORT = 25, ITEM_MOD_STAMINA_SHORT = 20 }
        end
        if eid == 99502 and rp == -39 and cachedGreens[99502] then
            -- Realistic 3.3.5a ItemRandomSuffix behavior: uid==0 yields ZERO stats, uid>0 yields real stats!
            if uid <= 0 then return {} end
            local strVal = math.floor(uid * 0.52)
            local staVal = math.floor(uid * 0.52)
            return { ITEM_MOD_STRENGTH_SHORT = strVal, ITEM_MOD_STAMINA_SHORT = staVal }
        end
        if eid == 99502 and rp == -40 and cachedGreens[99502] then
            if uid <= 0 then return {} end
            return { ITEM_MOD_STAMINA_SHORT = math.floor(uid * 0.60), ITEM_MOD_STRENGTH_SHORT = math.floor(uid * 0.45) }
        end
        return {}
    end
    -- Simulate real Custom_Attune.lua CustomAttuneItemStatus: returns attun=false when GetItemInfo(eid)==nil!
    _G.CustomAttuneItemStatus = function(eid, tier, sfx)
        local nm, _, q, _, _, _, _, _, eq = GetItemInfo(eid)
        if not nm or not eq or eq == "" then
            return false, false, nil, false
        end
        return false, false, nil, true
    end
    -- Player already owns 99502 with suffix -40 in bag (must NOT block 99502 with suffix -39!)
    _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
    _G.GetContainerItemLink = function(b, s)
        if b == 0 and s == 1 then return "|cff1eff00|Hitem:99502:0:0:0:0:0:-40:110|h[Кираса стража с меткой медведя]|h|r" end
        return nil
    end
    _G.GetItemCount = function(eid) return (eid == 99502) and 1 or 0 end

    -- 35.5: Negative randProp (-39) MUST estimate suffixFactor, repair poisoned 0-stat cache, and NOT be falsely flagged owned!
    AP:SetSetting("aucMaxPriceGold", 100)
    AP:SetSetting("aucMaxPerStatGold", 5)
    AP:SetSetting("aucSkipOwned", true)
    local candNeg = AP:BuildAuctionCandidate(99502, -39, 150000, 1, false, "Кираса стража с меткой победителя", 2, { ilvl = 162 })
    assert(candNeg ~= nil, "35.5a: Negative ItemRandomSuffix green item (-39) must NOT be dropped!")
    assert((candNeg.coreStatsSum or 0) > 50 and (candNeg.gainNowStats or 0) >= 10,
        "35.5b: Negative suffix item must compute real stats (repairing poisoned 0-cache)! got core=" .. tostring(candNeg.coreStatsSum) .. " gain=" .. tostring(candNeg.gainNowStats))
    assert(candNeg.isOwned == false and candNeg.ownedWhere == nil,
        "35.5c: Owning suffix -40 must NOT falsely mark suffix -39 as owned! got=" .. tostring(candNeg.ownedWhere))
    assert(candNeg.dedupKey == "99502:-39", "35.5d: dedupKey must include randProp! got=" .. tostring(candNeg.dedupKey))
    assert(candNeg.name:find("победителя", 1, true), "35.5e: Candidate name must keep full suffix! got=" .. tostring(candNeg.name))
    local okBuyNeg, codeNeg = AP:EvaluateAuctionAutoBuy(candNeg, AP.aucEngine.GetAutoBuyOpts())
    assert(okBuyNeg == true, "35.5f: Negative suffix green item must pass EvaluateAuctionAutoBuy! code=" .. tostring(codeNeg))

    -- 35.6: Owning suffix -40 MUST still mark suffix -40 itself as owned!
    local candOwnedSfx = AP:BuildAuctionCandidate(99502, -40, 150000, 1, false, "Кираса стража с меткой медведя", 2, { ilvl = 162 })
    assert(candOwnedSfx and candOwnedSfx.isOwned == true and candOwnedSfx.ownedWhere == "Сумки",
        "35.6: Exact owned suffix -40 must still be detected as owned!")

    -- 35.7: Uncached green item (99501, randProp=+601 "со знаком духа") MUST survive CanHeroAbsorb, warm via CacheItem, and pass auto-buy after warm!
    local candUncached = AP:BuildAuctionCandidate(99501, 601, 100000, 1, false, "Латы рыцаря со знаком духа", 2, { ilvl = 65 })
    assert(candUncached ~= nil, "35.7a: Uncached green suffix item must NOT be killed by CustomAttuneItemStatus cache-miss attun==false!")
    assert(candUncached.name == "Латы рыцаря со знаком духа" and candUncached.dedupKey == "99501:601",
        "35.7b: Uncached green suffix item must preserve server name & dedupKey!")

    -- Full 4-pass scan simulation returning both 99501 (uncached) and 99502 (-39)
    assert(AP:StartAuctionScan() == true, "35.7c: StartAuctionScan must start")
    for p = 1, 4 do
        fakeNow = fakeNow + 0.4
        _G._TickAll(0.4)
        local lastSent = sentAH[#sentAH]
        assert(lastSent and lastSent.p == "ACMSG_AH_SEARCH", "35.7d: Expected ACMSG_AH_SEARCH pass " .. p)
        local seq = tonumber(lastSent.m:match("^(%d+)\t"))
        if p == 3 then
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR",
                seq .. "\t99501\t601\t100000\t1\t0\t2\t60\t65\t4\t0\tЛаты рыцаря со знаком духа",
                "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR",
                seq .. "\t99502\t-39\t150000\t1\t0\t2\t72\t162\t4\t0\tКираса стража с меткой победителя",
                "WHISPER", UnitName("player"))
        end
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SE", seq .. "\t2\t2\tok", "WHISPER", UnitName("player"))
    end
    assert(warmRequested[99501] == true, "35.7e: Scan completion must automatically warm uncached green item 99501!")
    -- Advance 0.8s so scheduled warm rebuild fires and populates real stats for 99501!
    fakeNow = fakeNow + 0.8
    _G._TickAll(0.8)
    local eligAfterWarm = AP:GetAuctionAutoBuyPreview()
    local found99501, found99502 = nil, nil
    for _, c in ipairs(eligAfterWarm) do
        if c.itemId == 99501 and c.randProp == 601 then found99501 = c end
        if c.itemId == 99502 and c.randProp == -39 then found99502 = c end
    end
    assert(found99501 and (found99501.gainNowStats or 0) == 9,
        "35.7f: After cache warm, 99501 ('со знаком духа', 45 stats -> 20% = +9) must be eligible for auto-buy! got=" .. tostring(found99501 and found99501.gainNowStats))
    assert(found99502 and (found99502.gainNowStats or 0) >= 10,
        "35.7g: 99502 ('с меткой победителя', -39) must be eligible for auto-buy! got=" .. tostring(found99502 and found99502.gainNowStats))

    -- 35.8: Live Auto-Buy step (ASMSG_AH_IT with exact server lot.suffix=120) must upgrade estimated stats to exact server stats and send BID!
    assert(AP:StartAuctionAutoBuy() == true, "35.8a: StartAuctionAutoBuy must start for green suffix items")
    fakeNow = fakeNow + 0.4
    _G._TickAll(0.4)
    local lastItReq = sentAH[#sentAH]
    assert(lastItReq and lastItReq.p == "ACMSG_AH_ITEMS", "35.8b: Expected ACMSG_AH_ITEMS")
    local itSeq = tonumber(lastItReq.m:match("^(%d+)\t"))
    local reqEntry = tonumber(lastItReq.m:match("^%d+\t(%d+)\t"))
    local reqRp = tonumber(lastItReq.m:match("^%d+\t%d+\t(%-?%d+)"))
    local lotPrice = (reqEntry == 99501) and 100000 or 150000
    local lotSuffix = (reqEntry == 99502) and 120 or 0
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT",
        itSeq .. "\t88001\t1\t0\t" .. lotPrice .. "\t" .. lotPrice .. "\t4\t0\t" .. reqRp .. "\t" .. lotSuffix .. "\t0",
        "WHISPER", UnitName("player"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", itSeq .. "\t1\t1\tok", "WHISPER", UnitName("player"))
    fakeNow = fakeNow + 0.4
    _G._TickAll(0.4)
    local bidMsg = sentAH[#sentAH]
    assert(bidMsg and bidMsg.p == "ACMSG_AH_BID" and bidMsg.m == ("88001\t" .. lotPrice),
        "35.8c: Live auto-buy must send ACMSG_AH_BID for green random-suffix lot! got=" .. tostring(bidMsg and bidMsg.p) .. " " .. tostring(bidMsg and bidMsg.m))

    -- 35.9: Automatic priority sorting: missing items bubble UP, owned/bought/skipped sink to BOTTOM in all sort modes!
    -- Confirm the live BID succeeded for reqEntry (99501 or 99502:-39)
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t1\tВы купили предмет.", "WHISPER", UnitName("player"))
    AP:StopAuctionEngine("test done", true)
    -- Inject a super-cheap owned item (99502:-40 at 1g, higher stats) + a super-cheap skipped missing item into scanResults
    local ownedCheap = AP:BuildAuctionCandidate(99502, -40, 10000, 1, false, "Кираса стража с меткой медведя", 2, { ilvl = 162 })
    assert(ownedCheap and ownedCheap.isOwned == true, "35.9a: Owned cheap item must be built")
    ownedCheap.gainNowStats = 999
    ownedCheap.goldPerStat = 0.001
    table.insert(AP.aucEngine.scanResults, 1, ownedCheap)
    local boughtKey = reqEntry .. ":" .. reqRp
    local otherKey = (reqEntry == 99501) and "99502:-39" or "99501:601"
    for _, mode in ipairs({ "gps", "price", "stats" }) do
        AP:SetSetting("aucSortBy", mode)
        local ordered = AP:GetActiveAuctionCandidates()
        assert(#ordered == 3, "35.9b: Expected 3 scan items for mode=" .. mode .. ", got=" .. tostring(#ordered))
        assert(ordered[1].dedupKey == otherKey,
            "35.9c (" .. mode .. "): Unbought/unowned missing item (" .. otherKey .. ") MUST bubble to #1! got=" .. tostring(ordered[1].dedupKey))
        assert(ordered[2].dedupKey == "99502:-40",
            "35.9d (" .. mode .. "): Already-owned [Есть] item MUST sink below missing items despite 1g price & +999 stats! got=" .. tostring(ordered[2].dedupKey))
        assert(ordered[3].dedupKey == boughtKey,
            "35.9e (" .. mode .. "): Just-bought [Купл.] item (" .. boughtKey .. ") MUST sink to the very bottom! got=" .. tostring(ordered[3].dedupKey))
    end
    -- Verify AP_AuctionFrame UI reflects the new top item immediately after refresh!
    AP:SetSetting("aucSortBy", "gps")
    AP:RefreshAuctionHelper()
    local af = _G.AP_AuctionFrame
    if af and af:IsShown() and af.rows and af.rows[1] and af.rows[1]._it then
        assert(af.rows[1]._it.dedupKey == otherKey,
            "35.9f: AP_AuctionFrame row #1 must display the next missing item, not the bought one! got=" .. tostring(af.rows[1]._it.dedupKey))
    end
    -- Verify right-click skip immediately sinks the remaining missing item below unskipped missing items
    AP:ToggleAuctionSessionSkip(AP:GetActiveAuctionCandidates()[1])
    local skippedItem = AP:GetActiveAuctionCandidates()[1]
    assert(skippedItem and AP.aucEngine.sessionSkipped[skippedItem.dedupKey] == true,
        "35.9g: Skipped item sits above [Есть]/[Купл.] when no unskipped missing items remain")
    -- Reset session restores bought item to top (unowned) while [Есть] stays at the bottom!
    AP:ResetAuctionSession()
    local afterReset = AP:GetActiveAuctionCandidates()
    assert(afterReset[#afterReset].dedupKey == "99502:-40",
        "35.9h: After session reset, already-owned [Есть] item MUST stay at the bottom! got=" .. tostring(afterReset[#afterReset].dedupKey))

    _G.PrimeAuctionHouseFrame:Hide()
    ''')

    print("SUITE 35 VALDRIS REFUND TIMER & AH GREEN SUFFIXES: PASSED")


def run_suite_36_ibput_refund_and_valdris_perf():
    """Suite 36:
    (1) ItemBank Auto-Put skips vendor-refundable & raid-tradeable items (eliminates UIErrorsFrame + error sound spam)
        and backs off properly on server rejection (no 30s spam loop).
    (2) Valdris Auto-Upgrader bugfixes & speed-ups: full-bag relocation without 2.5s freeze, smart st=13 rule vs
        zero-stock blocking, st=25 handling, ItemBank 160ms throttle spacing & transient retry, adaptive margin
        recovery, and zero candidate rescans during OnUpdate button countdown."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    for fn in read_toc_lua_files(AP_ROOT, "AttuneParser.toc"):
        lua.execute(open(os.path.join(AP_ROOT, fn), encoding="utf-8").read())

    lua.execute(r'''
    local AP = AttuneParser
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")

    local fakeNow = 1000.0
    local inCombat = false
    local sentAddon = {}
    local sentSrv = {}
    _G.GetTime = function() return fakeNow end
    _G.InCombatLockdown = function() return inCombat end
    _G.UnitAffectingCombat = function() return inCombat end
    _G.UnitIsDeadOrGhost = function() return false end
    _G.CursorHasItem = function() return false end
    _G.SendAddonMessage = function(p, m, ch)
        table.insert(sentAddon, { p = p, m = m, ch = ch })
    end
    _G.SendServerMessage = function(p, m)
        table.insert(sentSrv, { p = p, m = m })
    end

    -- =========================================================================
    -- PART A: ItemBank Auto-Put vendor refund & raid-trade lock guard (NO SPAM)
    -- =========================================================================
    local bagA = {
        [0] = {
            [1] = "|cffa335ee|Hitem:40684:0:0:0:0:0:0:0|h[Возвратный тринкет]|h|r",
            [2] = "|cffa335ee|Hitem:40686:0:0:0:0:0:0:0|h[Рейдовый шлем с обменом]|h|r",
            [3] = "|cffa335ee|Hitem:40687:0:0:0:0:0:0:0|h[Обычный пояс без таймера]|h|r",
        },
    }
    _G.GetContainerNumSlots = function(b) return (b == 0) and 4 or 0 end
    _G.GetContainerItemLink = function(b, s) return bagA[b] and bagA[b][s] end
    _G.GetContainerItemInfo = function(b, s)
        if bagA[b] and bagA[b][s] then return "ic_gear", 1, false, 4, false, false, bagA[b][s] end
        return nil
    end
    _G.GetItemInfo = function(q)
        local eid = tonumber(tostring(q or ""):match("item:(%d+)")) or tonumber(q)
        if eid == 40684 then return "Возвратный тринкет", bagA[0][1], 4, 200, 80, "Доспехи", "Разное", 1, "INVTYPE_TRINKET", "ic1" end
        if eid == 40686 then return "Рейдовый шлем с обменом", bagA[0][2], 4, 251, 80, "Доспехи", "Латы", 1, "INVTYPE_HEAD", "ic2" end
        if eid == 40687 then return "Обычный пояс без таймера", bagA[0][3], 4, 251, 80, "Доспехи", "Латы", 1, "INVTYPE_WAIST", "ic3" end
        if eid == 66001 then return "Эпик 277 дорогой", "|cffa335ee|Hitem:66001:0:0:0:0:0:0:0|h[Эпик 277 дорогой]|h|r", 4, 277, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "ic4" end
        if eid == 66002 then return "Дешевый синий 200", "|cff0070dd|Hitem:66002:0:0:0:0:0:0:0|h[Дешевый синий 200]|h|r", 3, 200, 80, "Доспехи", "Латы", 1, "INVTYPE_WRIST", "ic5" end
        if eid == 66003 then return "Релокейт наручи", "|cffa335ee|Hitem:66003:0:0:0:0:0:0:0|h[Релокейт наручи]|h|r", 4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_WRIST", "ic6" end
        if eid == 66004 then return "Уже поглощен 25", "|cffa335ee|Hitem:66004:0:0:0:0:0:0:0|h[Уже поглощен 25]|h|r", 4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_FEET", "ic7" end
        return nil
    end
    _G.CustomAttuneItemStatus = function(eid, tier, sfx)
        if eid == 40684 or eid == 40686 or eid == 40687 then
            return false, false, 0, true -- unabsorbed -> eligible for ibAutoPut unabsorbed mode!
        end
        if eid >= 66001 and eid <= 66004 then
            return (tier == 0), false, (tier == 0 and 100 or 0), true
        end
        return false, false, nil, false
    end

    local origCF = _G.CreateFrame
    local partATipActive = true
    _G.CreateFrame = function(ft, nm, parent, tmpl)
        local fr = origCF(ft, nm, parent, tmpl)
        if nm == "AP_ValdrisRefundScanTip" then
            fr.SetBagItem = function(self, bag, slot)
                self.lines = {}
                if partATipActive and bag == 0 and slot == 1 then
                    self.lines = { "Возвратный тринкет", "Персональный предмет", "Предмет можно вернуть торговцу в течение 39 мин и получить 50% от его стоимости." }
                elseif partATipActive and bag == 0 and slot == 2 then
                    self.lines = { "Рейдовый шлем с обменом", "Персональный предмет", "Вы можете передать этот предмет игрокам, участвовавшим в его получении, в течение 1 ч 45 мин." }
                else
                    self.lines = { "Обычный предмет", "Персональный предмет" }
                end
            end
            fr.NumLines = function(self) return #(self.lines or {}) end
        end
        return fr
    end

    -- 36.1: Auto-Put MUST skip both vendor-refundable (0:1) & raid-tradeable (0:2) and deposit ONLY 0:3!
    AP:SetSetting("ibAutoPutMode", "unabsorbed")
    AP:SetItemBankAutoPut(true)
    sentAddon = {}
    local okP1, rP1, cP1 = AP:RunItemBankAutoPut(false)
    assert(okP1 == true and rP1 == "put" and cP1.eid == 40687,
        "36.1a: Auto-Put must skip refundable/tradeable items and put ONLY 40687! got=" .. tostring(cP1 and cP1.eid))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tput", "WHISPER", UnitName("player"))
    bagA[0][3] = nil
    fakeNow = fakeNow + 5.0
    local nBefore = #sentAddon
    local okP2, rP2 = AP:RunItemBankAutoPut(false)
    assert(okP2 == false and rP2 == "no_candidates" and #sentAddon == nBefore,
        "36.1b: Auto-Put must send ZERO ACMSG_IB_PUT packets for refundable/tradeable items! got=" .. tostring(rP2))
    local okMan, rMan = AP:RunItemBankAutoPut(true)
    assert(okMan == false and tostring(rMan):find("возврат/обмен: 2", 1, true),
        "36.1c: Manual Auto-Put status must report 2 skipped timed items! got=" .. tostring(rMan))

    -- 36.2: Server fallback (e.g., if sent during combat when tooltip scan was skipped): MUST NOT spam again after 35s!
    inCombat = true
    bagA[0][3] = "|cffa335ee|Hitem:40687:0:0:0:0:0:0:0|h[Обычный пояс без таймера]|h|r"
    fakeNow = fakeNow + 5.0
    local okC1 = AP:RunItemBankAutoPut(false)
    assert(okC1 == true, "36.2a: Put attempt during combat")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "5\tПредмет ещё можно вернуть торговцу - сначала дождитесь окончания срока возврата.", "WHISPER", UnitName("player"))
    fakeNow = fakeNow + 35.0 -- > old 30s timeout!
    local nBefore35 = #sentAddon
    local okC2 = AP:RunItemBankAutoPut(false)
    assert(okC2 == false and #sentAddon == nBefore35,
        "36.2b: Server refund rejection MUST back off >= 180s (must NOT re-spam after 35s)!")
    inCombat = false
    partATipActive = false
    AP:SetItemBankAutoPut(false)
    _G.CreateFrame = origCF

    -- =========================================================================
    -- PART B: Valdris Auto-Upgrader bugfixes & speed-ups
    -- =========================================================================
    local bagV = {
        [0] = {
            [1] = "|cffa335ee|Hitem:66001:0:0:0:0:0:0:0|h[Эпик 277 дорогой]|h|r",
            [2] = "|cff0070dd|Hitem:66002:0:0:0:0:0:0:0|h[Дешевый синий 200]|h|r",
            [3] = "|cffa335ee|Hitem:66004:0:0:0:0:0:0:0|h[Уже поглощен 25]|h|r",
        },
        [1] = {},
    }
    _G.GetContainerNumSlots = function(b) return (b == 0 or b == 1) and 4 or 0 end
    _G.GetContainerItemLink = function(b, s) return bagV[b] and bagV[b][s] end
    _G.GetContainerItemInfo = function(b, s)
        if bagV[b] and bagV[b][s] then return "ic_gear", 1, false, 4, false, false, bagV[b][s] end
        return nil
    end
    AP.forgeBag = { [0] = { [1] = 0, [2] = 0, [3] = 0 }, [1] = {} }
    _G.PRIME_ItemBank = { items = {}, cap = 400 }
    AP.serverSync.wh.loaded = true -- known empty index for the price ordering case
    local ipf = origCF("Frame", "ItemProgressFrame", UIParent)
    ipf:Show()
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_HELLO", "2:3:3000:120:1:1:1", "WHISPER", UnitName("player"))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_OPEN", "1", "WHISPER", UnitName("player"))

    -- 36.3: Smart st==13 with have > 0 (500/800) blocks rule 101 ONLY, NOT tier 1 -> cheaper 66002 STILL upgrades!
    --       And st==25 skips 66004 cleanly via absorbedMaxSession!
    sentSrv = {}
    local okStart = AP:StartValdrisAutoUpgrade()
    assert(okStart == true and sentSrv[#sentSrv].p == "ACMSG_IPROG_QUERY" and sentSrv[#sentSrv].m == "0:1",
        "36.3a: Highest ilvl item 66001 (0:1) queried first")
    -- Return st=13 with rule=101 and cost 70017,800,500 (have=500 > 0!)
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:1:1001:66001:0:0:1:101:13\t70017,800,500\tЭпик 277 дорогой", "WHISPER", UnitName("player"))
    assert(not AP.serverSync.valdris.blockedByTier[1] and AP.serverSync.valdris.blockedRules[101] == true,
        "36.3b: Partial-dust st=13 (have=500 > 0) must block rule 101 ONLY, NOT entire tier 1!")
    fakeNow = fakeNow + 0.45
    _G._TickAll(0.45)
    -- Next item is 66004 (ilvl 245 at 0:3) -> returns st=25 (already fully absorbed) -> moves on to 66002 (0:2)!
    assert(sentSrv[#sentSrv].p == "ACMSG_IPROG_QUERY" and sentSrv[#sentSrv].m == "0:3", "36.3c: Queries 66004 (0:3) next")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:3:1004:66004:0:0:1:102:25\t\tУже поглощен 25", "WHISPER", UnitName("player"))
    assert(AP.serverSync.valdris.absorbedMaxSession["66004:0"] == true, "36.3d: st=25 must record absorbedMaxSession!")
    fakeNow = fakeNow + 0.45
    _G._TickAll(0.45)
    -- Now cheaper 66002 (0:2) MUST be queried and upgraded!
    assert(sentSrv[#sentSrv].p == "ACMSG_IPROG_QUERY" and sentSrv[#sentSrv].m == "0:2",
        "36.3e: Cheaper tier-1 item 66002 (0:2) must still be queried when player has 500 dust! got=" .. tostring(sentSrv[#sentSrv].m))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:2:1002:66002:0:0:1:103:0\t70017,100,500\tДешевый синий 200", "WHISPER", UnitName("player"))
    assert(sentSrv[#sentSrv].p == "ACMSG_IPROG_DO" and sentSrv[#sentSrv].m == "0:2:1002",
        "36.3f: Cheaper item 66002 must immediately send ACMSG_IPROG_DO!")

    -- 36.4: Full-bag relocation: server moves upgraded 66002 from 0:2 -> 1:4 while RESULT still cites 0:2 -> resolves in 0ms!
    bagV[0][2] = nil
    bagV[1][4] = "|cff0070dd|Hitem:66002:0:0:0:0:0:0:0|h[Дешевый синий 200]|h|r"
    AP.serverSync.valdris.activeBankReturn = { entry = 66002, sfx = 0, bag = 0, slot = 2, link = bagV[1][4] }
    fakeNow = fakeNow + 0.08
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:2:66002:0:1:2002\tГотово", "WHISPER", UnitName("player"))
    assert(AP.serverSync.valdris.pendingRelocate == nil and AP.forgeBag[1][4] == 1,
        "36.4a: Full-bag relocation must immediately find moved item at 1:4 & set forgeBag[1][4]=1 (zero 2.5s freeze)! got=" .. tostring(AP.forgeBag[1][4]))
    assert(AP.serverSync.valdris.activeBankReturn and AP.serverSync.valdris.activeBankReturn.bag == 1 and AP.serverSync.valdris.activeBankReturn.slot == 4,
        "36.4b: activeBankReturn must follow relocated slot 1:4!")
    AP.serverSync.valdris.activeBankReturn = nil

    -- 36.5: Zero candidate rescans during running OnUpdate countdown!
    local candCalls = 0
    local origGVC = AP.GetValdrisCandidates
    AP.GetValdrisCandidates = function(self, ...)
        candCalls = candCalls + 1
        return origGVC(self, ...)
    end
    AP.serverSync.valdris.running = true
    AP.serverSync.valdris.pending = false
    AP.serverSync.valdris.lastBarUiAt = fakeNow - 1.0
    fakeNow = fakeNow + 0.25
    _G._TickAll(0.25)
    AP.GetValdrisCandidates = origGVC
    assert(candCalls == 0, "36.5: OnUpdate countdown refresh during Valdris running must perform ZERO GetValdrisCandidates rescans! got=" .. tostring(candCalls))

    -- 36.6: ItemBank transient throttle error on pendingBankTake must NOT permanently skip bt.guid!
    AP.serverSync.valdris.skip = {}
    AP.serverSync.valdris.pendingBankTake = { guid = 99901, entry = 66003, forge = 0, retries = 0, at = fakeNow }
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "2\tСлишком часто, подождите.", "WHISPER", UnitName("player"))
    assert(AP.serverSync.valdris.pendingBankTake == nil and not AP.serverSync.valdris.skip["ib:99901:0"],
        "36.6: Transient ItemBank throttle error must NOT permanently skip ib:99901:0!")

    AP:StopValdrisAutoUpgrade()
    ipf:Hide()
    ''')

    print("SUITE 36 ITEMBANK LOCK GUARD & VALDRIS PERF/BUGFIXES: PASSED")


def run_suite_37_autoequip_order_combat_and_perf(include_talorian=True):
    """Suite 37:
    (1) Auto-Equip order choice (sync / worst / best) across BOTH ItemBank and Bags + CycleItemBankEquipOrder.
    (2) Post-combat Auto-Equip: combat sleep -> PLAYER_REGEN_ENABLED fast bag+IB equip (including settling UnitAffectingCombat),
        casting guard + UNIT_SPELLCAST_STOP wakeup, smart PLAYER_EQUIPMENT_CHANGED (no 15s grace lockout when unabsorbed
        item is equipped by stock AutoSwap, full 15s grace preserved when absorbed/empty).
    (3) Performance & reliability fixes: BuildOwnedItemsIndex O(1) suffix lookup, IsStoreCacheBusy #134 guard,
        ibAutoPut & ibSplit transient throttle retry without abort/60s ban, TalorianTP critter cache, IsFlying/SpellIsTargeting
        guard, and autoPepeMerchant combat-exit restore."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    for fn in read_toc_lua_files(AP_ROOT, "AttuneParser.toc"):
        lua.execute(open(os.path.join(AP_ROOT, fn), encoding="utf-8").read())
    if include_talorian:
        for fn in read_toc_lua_files(TALORIAN_DIR, "TalorianTP.toc", skip_data=True):
            lua.execute(open(os.path.join(TALORIAN_DIR, fn), encoding="utf-8").read())

    lua.execute(r'''
    local AP = AttuneParser
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")

    local fakeNow = 2000.0
    local inCombatLock = false
    local affectingCombat = false
    local isCasting = false
    local sentAddon = {}
    local bagSwaps = {}
    local equip = {}
    local bags = { [0] = {} }
    local picked = nil

    _G.GetTime = function() return fakeNow end
    _G.InCombatLockdown = function() return inCombatLock end
    _G.UnitAffectingCombat = function() return affectingCombat end
    _G.UnitCastingInfo = function() return isCasting and "Hearthstone" or nil end
    _G.UnitChannelInfo = function() return nil end
    _G.SpellIsTargeting = function() return false end
    _G.UnitOnTaxi = function() return false end
    _G.UnitIsDeadOrGhost = function() return false end
    _G.UnitLevel = function() return 80 end
    _G.SendAddonMessage = function(p, m, ch)
        table.insert(sentAddon, { p = p, m = m, ch = ch })
    end
    _G.GetInventoryItemLink = function(u, slot) return equip[slot] end
    _G.GetContainerNumSlots = function(b) return (b == 0) and 8 or 0 end
    _G.GetContainerItemLink = function(b, s) return bags[b] and bags[b][s] end
    _G.GetContainerItemInfo = function(b, s)
        if bags[b] and bags[b][s] then return "ic", 1, false, 4, false, false, bags[b][s] end
        return nil
    end
    _G.ClearCursor = function() picked = nil end
    _G.CursorHasItem = function() return picked ~= nil end
    _G.PickupContainerItem = function(b, s)
        if bags[b] and bags[b][s] then
            picked = { b = b, s = s, link = bags[b][s] }
        end
    end
    _G.EquipCursorItem = function(invId)
        if picked then
            table.insert(bagSwaps, { invId = invId, link = picked.link })
            equip[invId] = picked.link
            bags[picked.b][picked.s] = nil
            picked = nil
        end
    end

    local ITEMS = {
        [71001] = { name = "Зеленая шапка 180", q = 2, ilvl = 180, loc = "INVTYPE_HEAD", done = false },
        [71002] = { name = "Эпическая шапка 264", q = 4, ilvl = 264, loc = "INVTYPE_HEAD", done = false },
        [71003] = { name = "Синяя грудь 200", q = 3, ilvl = 200, loc = "INVTYPE_CHEST", done = false },
        [71004] = { name = "Освоенный шлем БиС", q = 4, ilvl = 277, loc = "INVTYPE_HEAD", done = true },
        [71005] = { name = "Кольцо с суффиксом", q = 2, ilvl = 175, loc = "INVTYPE_FINGER", done = false },
    }
    _G.GetItemInfo = function(q)
        local eid = tonumber(tostring(q or ""):match("item:(%d+)")) or tonumber(q)
        local m = eid and ITEMS[eid]
        if not m then return nil end
        return m.name, "|cffffffff|Hitem:" .. eid .. ":0:0:0:0:0:0:0|h[" .. m.name .. "]|h|r", m.q, m.ilvl, 80, "Доспехи", "Латы", 1, m.loc, "ic_" .. eid
    end
    _G.CustomAttuneItemStatus = function(eid, forge, sfx)
        local m = ITEMS[eid]
        if not m then return false, false, 0, true end
        return m.done == true, false, m.done and 100 or 0, true
    end

    AP.autoSwap.groupMask = 31
    AP.autoSwap.qualMask = 60
    AP.autoSwap.orderWorst = false
    AP.autoSwap.boeAllowed = false
    AP:SetSetting("ibUseAAMask", false)
    AP:SetSetting("ibEquipFromBags", true)
    AP:SetSetting("ibAutoEquip", true)

    -- 37.1: Order selector (worst vs best vs sync) compares BOTH Bags and ItemBank fairly!
    -- Bag has Green 180 Head (71001), ItemBank has Epic 264 Head (71002)
    _G.PRIME_ItemBank = {
        cap = 500,
        items = {
            { guid = 91002, entry = 71002, forge = 0, suffix = 0, flags = 49, link = "item:71002:0:0:0:0:0:0:0" },
        },
    }
    bags[0][1] = "|cff1eff00|Hitem:71001:0:0:0:0:0:0:0|h[Зеленая шапка 180]|h|r"

    -- Under "worst" (overrides stock orderWorst=false!), Green 180 in BAG beats Epic 264 in IB!
    local ow1, mode1 = AP:SetItemBankEquipOrder("worst")
    assert(ow1 == true and mode1 == "worst", "37.1a: SetItemBankEquipOrder('worst') must set worst mode")
    local ok1, r1, c1 = AP:RunItemBankAutoEquip(true)
    assert(ok1 == true and r1 == "equipped_bag" and c1.entry == 71001,
        "37.1b: Under 'worst' order, Green 180 bag item must equip before Epic 264 IB item! got=" .. tostring(r1) .. "/" .. tostring(c1 and c1.entry))

    -- Reset and switch via CycleItemBankEquipOrder -> "best" (overrides stock orderWorst=true!)
    equip = {}
    bags[0][1] = "|cff1eff00|Hitem:71001:0:0:0:0:0:0:0|h[Зеленая шапка 180]|h|r"
    AP.autoSwap.orderWorst = true
    local ow2, mode2 = AP:CycleItemBankEquipOrder()
    assert(ow2 == false and mode2 == "best", "37.1c: Cycle from worst must flip to best! got=" .. tostring(mode2))
    sentAddon = {}
    local ok2, r2, c2 = AP:RunItemBankAutoEquip(true)
    assert(ok2 == true and r2 == "equipped" and c2.guid == 91002,
        "37.1d: Under 'best' order, Epic 264 IB item must equip before Green 180 bag item! got=" .. tostring(r2) .. "/" .. tostring(c2 and c2.guid))
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", UnitName("player"))

    -- Reset to "sync": inherits stock AP.autoSwap.orderWorst (currently true -> worst)
    local ow3, mode3 = AP:SetItemBankEquipOrder("sync")
    assert(ow3 == true and mode3 == "sync", "37.1e: sync mode must inherit stock orderWorst=true")
    -- One click from sync(worst) must immediately reverse to best!
    local ow4, mode4 = AP:CycleItemBankEquipOrder()
    assert(ow4 == false and mode4 == "best", "37.1f: Cycle from sync(worst) must reverse to best! got=" .. tostring(mode4))
    AP:SetItemBankEquipOrder("sync")
    AP.autoSwap.orderWorst = false

    -- 37.2: Post-combat exit + settling UnitAffectingCombat + bag equip!
    fakeNow = fakeNow + 5.0
    equip = {}
    _G.PRIME_ItemBank = { cap = 500, items = {} }
    bags[0][1] = "|cff0070dd|Hitem:71003:0:0:0:0:0:0:0|h[Синяя грудь 200]|h|r"
    bagSwaps = {}
    AP:SetSetting("ibEquipInCombat", false)
    inCombatLock = true
    affectingCombat = true
    local okC, rC = AP:RunItemBankAutoEquip(false)
    assert(okC == false and rC == "combat", "37.2a: Mid-combat with ibEquipInCombat=false must return combat")
    assert(AP.serverSync.ibEq.combatWaitRegen == true and AP.serverSync.ibEq.pending == false,
        "37.2b: Mid-combat sleep must NOT spin pending 1s poll!")

    -- PLAYER_REGEN_ENABLED fires while UnitAffectingCombat briefly lingers for 0.18s!
    inCombatLock = false
    affectingCombat = true
    _G._FireEvent("PLAYER_REGEN_ENABLED")
    fakeNow = fakeNow + 0.16
    _G._TickAll(0.16)
    assert(#bagSwaps == 0 and AP.serverSync.ibEq.pending == true,
        "37.2c: Lingering UnitAffectingCombat right after PLAYER_REGEN_ENABLED must queue fast 0.22s retry!")
    affectingCombat = false
    fakeNow = fakeNow + 0.25
    _G._TickAll(0.25)
    assert(#bagSwaps == 1 and equip[5] ~= nil,
        "37.2d: Once UnitAffectingCombat clears, post-combat bag item 71003 must equip immediately! swaps=" .. tostring(#bagSwaps))

    -- 37.3: Casting guard + immediate UNIT_SPELLCAST_STOP wakeup!
    fakeNow = fakeNow + 5.0
    equip = {}
    bags[0][1] = "|cff1eff00|Hitem:71001:0:0:0:0:0:0:0|h[Зеленая шапка 180]|h|r"
    bagSwaps = {}
    isCasting = true
    local okCast, rCast = AP:RunItemBankAutoEquip(false)
    assert(okCast == false and rCast == "casting", "37.3a: Active spell cast must defer auto-equip without error! got=" .. tostring(rCast))
    isCasting = false
    _G._FireEvent("UNIT_SPELLCAST_STOP", "player")
    fakeNow = fakeNow + 0.12
    _G._TickAll(0.12)
    assert(#bagSwaps == 1 and equip[1] ~= nil,
        "37.3b: UNIT_SPELLCAST_STOP must immediately resume auto-equip from bag! swaps=" .. tostring(#bagSwaps))

    -- 37.4: Smart PLAYER_EQUIPMENT_CHANGED:
    -- (a) Equipping an UNABSORBED item (e.g. stock AutoSwap after combat) must NOT trigger 15s grace lockout!
    fakeNow = fakeNow + 10.0
    AP.serverSync.ibEq.graceUntil = 0
    equip[1] = "|cff1eff00|Hitem:71001:0:0:0:0:0:0:0|h[Зеленая шапка 180]|h|r" -- unabsorbed!
    _G._FireEvent("PLAYER_EQUIPMENT_CHANGED", 1, true)
    assert((AP.serverSync.ibEq.graceUntil or 0) <= fakeNow,
        "37.4a: Stock AutoSwap equipping an UNABSORBED item must NOT freeze auto-equip for 15s!")
    -- (b) Equipping an ABSORBED BiS item MUST trigger 15s manual-swap grace protection!
    equip[1] = "|cffa335ee|Hitem:71004:0:0:0:0:0:0:0|h[Освоенный шлем БиС]|h|r" -- done=true!
    _G._FireEvent("PLAYER_EQUIPMENT_CHANGED", 1, true)
    assert((AP.serverSync.ibEq.graceUntil or 0) >= fakeNow + 14.0,
        "37.4b: Manually equipping an ABSORBED item must trigger 15s grace pause!")
    AP.serverSync.ibEq.graceUntil = 0

    -- 37.5: ibEquipFromBags=false cleanly skips bags!
    fakeNow = fakeNow + 5.0
    equip = {}
    bags[0][1] = "|cff1eff00|Hitem:71001:0:0:0:0:0:0:0|h[Зеленая шапка 180]|h|r"
    _G.PRIME_ItemBank = { cap = 500, items = {} }
    AP:SetSetting("ibEquipFromBags", false)
    local okNoBag, rNoBag = AP:RunItemBankAutoEquip(true)
    assert(okNoBag == false and rNoBag == "ib_empty", "37.5: ibEquipFromBags=false must skip bags! got=" .. tostring(rNoBag))
    AP:SetSetting("ibEquipFromBags", true)

    -- 37.6: O(1) BuildOwnedItemsIndex matches exact random suffix across bags & IB
    bags[0][1] = "|cff1eff00|Hitem:71005:0:0:0:0:0:-36:1234|h[Кольцо со знаком тигра]|h|r"
    _G.PRIME_ItemBank = {
        cap = 500,
        items = {
            { guid = 92001, entry = 71005, forge = 0, suffix = -58, link = "item:71005:0:0:0:0:0:-58:0" },
        },
    }
    local oIdx = AP:BuildOwnedItemsIndex()
    local own36, wh36 = AP:GetItemOwnedWhere(71005, -36, oIdx)
    local own58, wh58 = AP:GetItemOwnedWhere(71005, -58, oIdx)
    local own99, wh99 = AP:GetItemOwnedWhere(71005, -99, oIdx)
    assert(own36 == true and wh36 == "Сумки", "37.6a: Owned index must find -36 in bags")
    assert(own58 == true and wh58 == "Банк вещей", "37.6b: Owned index must find -58 in IB")
    assert(own99 == false and wh99 == nil, "37.6c: Owned index must NOT false-match -99 suffix")

    -- 37.7: IsStoreCacheBusy #134 protection
    _G.StoreFrame = { IsShown = function() return true end }
    assert(AP:IsStoreCacheBusy() == true, "37.7a: IsStoreCacheBusy must detect open StoreFrame")
    _G.StoreFrame = { IsShown = function() return false end }
    _G.PrimeCacheWarmer = { StoreBusy = function() return true end }
    assert(AP:IsStoreCacheBusy() == true, "37.7b: IsStoreCacheBusy must detect PrimeCacheWarmer.StoreBusy()")
    _G.PrimeCacheWarmer = nil
    assert(AP:IsStoreCacheBusy() == false, "37.7c: IsStoreCacheBusy must return false when idle")

    -- 37.8: ibAutoPut & ibSplit transient throttle retries (no 60s ban / no batch abort!)
    AP.serverSync.ibPut.failUntil = {}
    AP.serverSync.ibPut.failStrikes = {}
    AP.serverSync.ibPut.thrRetries = 0
    AP.serverSync.ibPut.inFlightKey = "71003:0"
    AP.serverSync.ibPut.inFlightAt = fakeNow
    AP:SetSetting("ibAutoPut", true)
    AP.serverSync.onIBPutRes(2, "Слишком часто, подождите")
    assert((AP.serverSync.ibPut.failUntil["71003:0"] or 0) == 0 and AP.serverSync.ibPut.pending == true,
        "37.8a: ibAutoPut transient throttle must retry without 60s failUntil ban!")
    AP:SetSetting("ibAutoPut", false)

    AP.serverSync.ibSplit.running = true
    AP.serverSync.ibSplit.thrRetries = 0
    AP.serverSync.ibSplit.failUntil = {}
    AP.serverSync.ibSplit.inFlightKind = "split"
    AP.serverSync.ibSplit.inFlightGuid = 55501
    AP.serverSync.onIBSplitRes(2, "Слишком часто")
    assert(AP.serverSync.ibSplit.running == true and AP.serverSync.ibSplit.pending == true and not AP.serverSync.ibSplit.failUntil[55501],
        "37.8b: ibSplit transient throttle must retry without aborting batch or banning guid!")
    AP.serverSync.ibSplit.inFlightKind = "split"
    AP.serverSync.ibSplit.inFlightGuid = 55501
    AP.serverSync.onIBSplitRes(5, "Недостаточно навыка")
    assert(AP.serverSync.ibSplit.running == false and (AP.serverSync.ibSplit.failUntil[55501] or 0) > fakeNow,
        "37.8c: ibSplit real error must stop and ban inFlightGuid!")
    ''')

    if include_talorian:
        lua.execute(r'''
        local TTP = TalorianTP
        _G._FireEvent("ADDON_LOADED", "TalorianTP")
        _G._FireEvent("PLAYER_LOGIN")

        -- 37.9: TalorianTP companion cache O(1) lookup + IsFlying/SpellIsTargeting guard + autoPepeMerchant combat restore
        local compCalls = 0
        _G.GetNumCompanions = function(t) return (t == "CRITTER") and 20 or 0 end
        _G.GetCompanionInfo = function(t, idx)
            compCalls = compCalls + 1
            if idx == 14 then return 500031, "Талориан", 91200, "ic", false end
            if idx == 18 then return 500032, "Кладбоша", 92026, "ic", false end
            return 100 + idx, "Питомец " .. idx, 10000 + idx, "ic", false
        end
        TTP._comp.critterCache = nil
        local idx1 = TTP.FindCritterCompanion(91200, "Талориан", "талориан")
        assert(idx1 == 14 and compCalls == 14, "37.9a: Initial scan finds Talorian at 14, calls=" .. tostring(compCalls))
        compCalls = 0
        local idx2 = TTP.FindCritterCompanion(91200, "Талориан", "талориан")
        assert(idx2 == 14 and compCalls == 1, "37.9b: Cached critter lookup must be O(1) (1 GetCompanionInfo call)! got=" .. tostring(compCalls))

        _G.InCombatLockdown = function() return false end
        _G.UnitAffectingCombat = function() return false end
        _G.IsMounted = function() return false end
        _G.IsStealthed = function() return false end
        _G.UnitInVehicle = function() return false end
        _G.UnitUsingVehicle = function() return false end
        _G.UnitOnTaxi = function() return false end
        _G.UnitIsDeadOrGhost = function() return false end
        _G.UnitCastingInfo = function() return nil end
        _G.UnitChannelInfo = function() return nil end
        _G.IsFlying = function() return true end
        _G.SpellIsTargeting = function() return false end
        assert(TTP.IsCompanionReadyToCall(14, 91200) == false, "37.9c: IsCompanionReadyToCall must block while flying")
        _G.IsFlying = function() return false end
        _G.SpellIsTargeting = function() return true end
        assert(TTP.IsCompanionReadyToCall(14, 91200) == false, "37.9d: IsCompanionReadyToCall must block while SpellIsTargeting")
        _G.SpellIsTargeting = function() return false end
        assert(TTP.IsCompanionReadyToCall(14, 91200) == true, "37.9e: IsCompanionReadyToCall must allow when ready")

        -- autoPepeMerchant: MERCHANT_CLOSED during combat -> restores saved Pepe mask cleanly on PLAYER_REGEN_ENABLED!
        local pepeSent = {}
        -- Earlier bank tests freeze GetTime. Restore the event driver's clock.
        _G._TIME = GetTime()
        _G.GetTime = function() return _G._TIME end
        _G.PrimePepe = { cur = 1, mask = 31, sel = 7, slots = 3, Send = function(b) table.insert(pepeSent, b) end }
        local sc = TTP.serverCtrl
        sc.pepe.cur = 1; sc.pepe.mask = 31; sc.pepe.sel = 7; sc.pepe.slots = 3
        TalorianTP_DB.serverCtrl = TalorianTP_DB.serverCtrl or {}
        TalorianTP_DB.serverCtrl.autoPepeMerchant = true
        _G.MerchantFrame = { IsShown = function() return true end }
        _G._FireEvent("MERCHANT_SHOW")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PEPE_STATE", "1 31 16 5", "WHISPER", "TestHero")
        assert(sc.pepe.lastMerchSwap == 7, "37.9f: MERCHANT_SHOW must save previous Pepe mask")
        -- Combat starts while merchant closes!
        _G.InCombatLockdown = function() return true end
        _G.MerchantFrame = { IsShown = function() return false end }
        _G._FireEvent("MERCHANT_CLOSED")
        assert(sc.pepe.lastMerchSwap == 7, "37.9g: MERCHANT_CLOSED in combat must keep lastMerchSwap pending")
        pepeSent = {}
        _G.InCombatLockdown = function() return false end
        _G._FireEvent("PLAYER_REGEN_ENABLED")
        assert(sc.pepe.lastMerchSwap == 7 and sc.pepe.sel == 16)
        for i=1,16 do _G._TickAll(0.1) end
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PEPE_STATE", "1 31 7 5", "WHISPER", "TestHero")
        assert(sc.pepe.lastMerchSwap == nil and sc.pepe.sel == 7,
            "37.9h: PLAYER_REGEN_ENABLED must restore deferred Pepe merchant swap! sel=" .. tostring(sc.pepe.sel))
        ''')

    print(f"SUITE 37 AUTO-EQUIP ORDER, POST-COMBAT & PERF/BUGFIXES: PASSED (include_talorian={include_talorian})")


def run_suite_38_final_audit_bugfixes(include_talorian=True):
    """Suite 38: Comprehensive Final Audit regression tests across AttuneParser (Core, UI, Integrations) and TalorianTP."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    files = [
        *ap_toc_rels(),
    ]
    if include_talorian:
        files.extend(ttp_toc_rels(skip_data=True))
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    lua.execute(r'''
    local AP = AttuneParser
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")

    -- 38.1a: AP.Norm UTF-8 'л' integrity (must NOT mangle 0xD0 0xBB via '«»' inside [...])
    local norm1 = AP.Norm("«Увеличивает опыт поглощения на 10%»")
    assert(norm1:find("поглощения", 1, true) and norm1:find("увеличивает", 1, true),
        "38.1a: AP.Norm must preserve Russian letter 'л' without UTF-8 corruption! got=" .. tostring(norm1))

    -- 38.1b: ASMSG_PETLOOT_STATE / ITEMS / ITEM explicit counter (no #v+1=nil shift) + page/pages preserved on same rev
    local plState = "12345:0:0:0:0:1:2:0:10:350:0:0:0:0:0:0:0:0:0:4:77:7:8:0:0:0:0:1:300"
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PETLOOT_STATE", plState, "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PETLOOT_ITEMS", "2:4:10", "WHISPER", "TestHero")
    -- Re-receiving same-rev STATE must preserve page=2, pages=4!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PETLOOT_STATE", plState, "WHISPER", "TestHero")
    assert(AP.petLootState.page == 2 and AP.petLootState.pages == 4 and AP.petLootState.balance == 12345 and AP.petLootState.dspSkill == 300,
        "38.1b: ASMSG_PETLOOT_STATE must preserve page/pages/balance/dspSkill! page=" .. tostring(AP.petLootState.page))
    -- Empty field in middle (empty count -> 0 -> fallback 1, without shifting forgeTier/sfx/dspReq!)
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PETLOOT_ITEM", "0:9001:40384::2:5000:0:12:150", "WHISPER", "TestHero")
    local pli = AP.petLootItems[9001]
    assert(pli and pli.itemId == 40384 and pli.count == 1 and pli.forgeTier == 2 and pli.sfx == 12 and pli.dspReq == 150,
        "38.1b2: ASMSG_PETLOOT_ITEM must not shift fields on empty token! sfx=" .. tostring(pli and pli.sfx))

    -- 38.1c: ASMSG_ATC_ZONE Format 2 with positive suffix must NOT mark base eid absorbed
    AP.serverAbsorbedItems = {}
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_ZONE", "1:77701:15:100:1:1", "WHISPER", "TestHero")
    assert(AP.serverAbsorbedItems[77701] == nil,
        "38.1c: ASMSG_ATC_ZONE positive-suffix record must not pollute serverAbsorbedItems[baseEid]!")

    -- 38.1d: BuildItemTooltip renders МР5 (stat 43) and ХП5 (stat 46)
    AP.Data.Items[88902] = "4|4|5|4|245|80|1000|1|0|999100|-1|0|43:20,46:15|ТестМП5"
    local tipLines38 = {}
    local mockTip38 = {
        ClearLines = function() end,
        SetText = function(_, s) table.insert(tipLines38, tostring(s or "")) end,
        AddLine = function(_, s) table.insert(tipLines38, tostring(s or "")) end,
        AddDoubleLine = function(_, l, r) table.insert(tipLines38, tostring(l or "") .. " " .. tostring(r or "")) end,
    }
    AP:BuildItemTooltip(mockTip38, 88902)
    local joined38 = table.concat(tipLines38, "\n")
    assert(joined38:find("МР5 +20", 1, true) and joined38:find("ХП5 +15", 1, true),
        "38.1d: BuildItemTooltip must render МР5 (43) and ХП5 (46)! got=" .. joined38)

    -- 38.1e: GetRecommendations does NOT mutate shared zoneCache entry
    AP.Data.Zones[999100] = { name = "CopyTestZone", exp = 3, isRaid = false }
    AP.Data.ZoneItems[999100] = { 88901 }
    AP.Data.Items[88901] = "4|4|5|4|245|80|1000|1|0|999100|-1|0|7:50,4:50|ТестКопии"
    AP:InvalidateCaches(false)
    local zaRaw = AP:GetZoneAnalysis(999100, { scope = "hero" })
    local recs = AP:GetRecommendations({ mode = "combined", scope = "hero", limit = 500 })
    assert(zaRaw.recScore == nil and zaRaw.isLocked == nil,
        "38.1e: GetRecommendations must shallow-copy za instead of mutating shared zoneCache!")

    -- 38.2: AttuneParserGithubLinkEditBox, AttuneParserBugLinkEditBox & ShowGithubLinkDialog use latest release + Telegram
    AP:OpenUI("settings")
    local ghe = _G.AttuneParserGithubLinkEditBox
    assert(ghe, "38.2: AttuneParserGithubLinkEditBox must exist")
    assert(tostring(AP.GITHUB_URL):find("/releases/latest", 1, true), "38.2a: AP.GITHUB_URL must point to /releases/latest!")
    ghe:SetText("")
    ghe._scripts.OnTextChanged(ghe)
    assert(ghe:GetText() == AP.GITHUB_URL, "38.2: OnTextChanged must restore exact GitHub latest release URL after Backspace/Delete!")
    local bge = _G.AttuneParserBugLinkEditBox
    assert(bge, "38.2b: AttuneParserBugLinkEditBox must exist")
    assert(bge:GetText() == "https://t.me/sodooqie", "38.2c: AttuneParserBugLinkEditBox must show https://t.me/sodooqie!")
    bge:SetText("")
    bge._scripts.OnTextChanged(bge)
    assert(bge:GetText() == "https://t.me/sodooqie", "38.2d: AttuneParserBugLinkEditBox must restore Telegram URL on OnTextChanged!")
    local ld = AP:ShowGithubLinkDialog("9.9.9")
    assert(ld and ld.editBox and ld.editBox:GetText() == "https://github.com/Soodoqie/AttuneParser/releases/latest",
        "38.2e: ShowGithubLinkDialog must show latest release URL! got=" .. tostring(ld and ld.editBox and ld.editBox:GetText()))
    ld:Hide()
    if type(_G.TalorianTP) == "table" then
        assert(tostring(_G.TalorianTP.GITHUB_URL):find("/releases/latest", 1, true),
            "38.2f: TalorianTP.GITHUB_URL must point to /releases/latest!")
        if type(_G.TalorianTP.ShowGithubLinkDialog) == "function" then
            local tld = _G.TalorianTP:ShowGithubLinkDialog("9.9.9")
            assert(tld and tld.editBox and tld.editBox:GetText() == "https://github.com/Soodoqie/TalorianTP/releases/latest",
                "38.2g: TalorianTP:ShowGithubLinkDialog must show latest release URL! got=" .. tostring(tld and tld.editBox and tld.editBox:GetText()))
            tld:Hide()
        end
    end

    -- 38.3a: Uppercase ASMSG_WH_RESET/SET + multi-chunk ASMSG_WH_IBG append + ASMSG_IB_DEL decrement
    local SS = AP.serverSync
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WH_RESET", "IB", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WH_SET", "BK\t40384:2", "WHISPER", "TestHero")
    assert(SS.wh.bk[40384] == 2, "38.3a1: Uppercase ASMSG_WH_SET 'BK' must populate SS.wh.bk!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WH_IBG", "1001:40384;1002:40384", "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WH_IBG", "1003:40385", "WHISPER", "TestHero")
    assert(SS.wh.ibg[1001] == 40384 and SS.wh.ibg[1002] == 40384 and SS.wh.ibg[1003] == 40385 and SS.wh.ib[40384] == 2,
        "38.3a2: Multi-chunk ASMSG_WH_IBG must append instead of wiping previous chunks!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DEL", "1001", "WHISPER", "TestHero")
    assert(SS.wh.ibg[1001] == nil and SS.wh.ib[40384] == 1,
        "38.3a3: ASMSG_IB_DEL must decrement SS.wh.ib[eid] cleanly!")

    -- 38.3b: ASMSG_WB_CD marathon counters (909998/909997) separated from SS.wb.cd + ASMSG_WV2_WBOSS readyU=0 clear
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WB_CD", "10000\t1\t910060:15000;909998:3;909997:1", "WHISPER", "TestHero")
    assert(SS.wb.cd[909998] == nil and SS.wb.cd[909997] == nil and SS.wb.marathonDone == 3 and SS.wb.marathonFail == 1,
        "38.3b1: Marathon counters 909998/909997 must not pollute SS.wb.cd!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WV2_WBOSS", "0\t1\t0\t910060\t0\t0\t0\tХмуродроб", "WHISPER", "TestHero")
    assert(SS.wb.cd[910060] == nil, "38.3b2: ASMSG_WV2_WBOSS readyU==0 must clear expired SS.wb.cd entry!")

    -- 38.3c: ibSplit blocks SPLITN on enchanted/mixed-forge buckets & defers doneCount until ACK
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RESET", "5\t200\t0\t1\t450\t1\t0\t5\t1", "WHISPER", "TestHero")
    local origCais38 = _G.CustomAttuneItemStatus
    _G.CustomAttuneItemStatus = function(eid, f, sfx)
        if eid == 71111 then return true, false, 100, true end
        if eid == 71112 then return true, false, 100, true end
        return origCais38 and origCais38(eid, f, sfx) or false, false, 0, true
    end
    -- 71111 has 1 enchanted copy (perm=3789) -> must NOT batch via SPLITN!
    -- 71112 has mixed forge tiers 1 and 3 -> must NOT batch via SPLITN!
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ITEM",
        "9901:71111:0:3789:0:0:0:3:0:49:100:50:1;9902:71111:0:0:0:0:0:3:0:49:100:50:1;9903:71112:0:0:0:0:0:1:0:49:100:50:1;9904:71112:0:0:0:0:0:1:0:49:100:50:1;9905:71112:0:0:0:0:0:3:0:49:100:50:1",
        "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DONE", "", "WHISPER", "TestHero")
    local sp38 = AP:GetItemBankSplitPlan(false)
    for _, g in ipairs(sp38.groups or {}) do
        assert(g.canBatch == false, "38.3c1: Enchanted or mixed-forge bucket must never use ACMSG_IB_SPLITN! eid=" .. tostring(g.entry))
    end
    local okS38 = AP:StartItemBankSplit(false)
    assert(okS38 == true and (SS.ibSplit.doneCount or 0) == 0,
        "38.3c2: doneCount must stay 0 before server ACK!")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tsplit", "WHISPER", "TestHero")
    assert(SS.ibSplit.doneCount == 0 and SS.ibSplit.withdrawn, "38.3c3: withdrawal alone is not a successful disenchant")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DEL", tostring(SS.ibSplit.inFlightGuid), "WHISPER", "TestHero")
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_DSP_RES", "ok\t413050\t1\t0\t0\t0\t100", "WHISPER", "TestHero")
    assert(SS.ibSplit.doneCount == 1, "38.3c4: single DSP result must count once")
    AP:StopItemBankSplit()
    _G.CustomAttuneItemStatus = origCais38

    -- 38.3d: Mor'Kel ASMSG_MORKEL_OPEN clears stale morkelLive.byEntry & GetMorKelSetsProgress sets statsKnown
    SS.morkelLive.byEntry[99999] = { status = 0, cost = { { item = 47241, count = 50 } } }
    _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_MORKEL_OPEN", "3", "WHISPER", "TestHero")
    assert(SS.morkelLive.byEntry[99999] == nil, "38.3d1: ASMSG_MORKEL_OPEN must clear stale morkelLive.byEntry!")
    local mkProg = AP:GetMorKelSetsProgress({ classFilter = "ALL" })
    assert(mkProg.groups and #mkProg.groups > 0 and mkProg.groups[1].items[1].statsKnown ~= nil,
        "38.3d2: GetMorKelSetsProgress items must expose statsKnown & coreStatsSum!")

    -- 38.3e: Valdris StopValdrisAutoUpgrade("closed") keeps pendingRelocate alive when activeEquippedRestore is pending
    SS.valdris.running = true
    SS.valdris.activeEquippedRestore = { invSlot = 5, entry = 40384, sfx = 0, bag = 0, slot = 1 }
    SS.valdris.pendingRelocate = { entry = 40384, sfx = 0, fromBag = 0, fromSlot = 1, rBag = 0, rSlot = 2, to = 1, at = GetTime() }
    AP:StopValdrisAutoUpgrade("closed")
    assert(SS.valdris.pendingRelocate ~= nil and SS.valdris.activeEquippedRestore ~= nil,
        "38.3e: StopValdrisAutoUpgrade must keep pendingRelocate & activeEquippedRestore alive until bag relocation finishes!")
    SS.valdris.pendingRelocate = nil
    SS.valdris.activeEquippedRestore = nil
    ''')

    if include_talorian:
        lua.execute(r'''
        local TTP = TalorianTP
        _G._FireEvent("ADDON_LOADED", "TalorianTP")
        _G._FireEvent("PLAYER_LOGIN")

        -- 38.4a: Russian masculine consonant-ending genitive ("Артас" -> "Спутник Артаса")
        local oUN, oUE, oUIP, oUG = _G.UnitName, _G.UnitExists, _G.UnitIsPlayer, _G.UnitGUID
        local oGNC, oGCI = _G.GetNumCompanions, _G.GetCompanionInfo
        _G.UnitName = function(u)
            if u == "player" then return "Артас" end
            if u == "target" then return "Талориан" end
            return oUN and oUN(u) or nil
        end
        _G.UnitExists = function(u) return u == "target" end
        _G.UnitIsPlayer = function() return false end
        _G.UnitGUID = function(u) return u == "target" and "0xF13007A13F000001" or "0x0000000000000001" end
        _G.GetNumCompanions = function() return 1 end
        _G.GetCompanionInfo = function() return 1, "Талориан", 91200, "", 1 end
        TalorianTP._comp.critterCache = nil
        local tip = _G.TalorianUnitScanTooltip or CreateFrame("GameTooltip", "TalorianUnitScanTooltip", UIParent, "GameTooltipTemplate")
        tip.SetUnit = function(self)
            _G.TalorianUnitScanTooltipTextLeft2 = { GetText = function() return "<Спутник Артаса>" end }
            self._nl = 2
        end
        tip.NumLines = function(self) return self._nl or 0 end
        local oSRT, oGRT = _G.SetRaidTarget, _G.GetRaidTargetIndex
        local markedTarget = false
        _G.GetRaidTargetIndex = function() return nil end
        _G.SetRaidTarget = function(u, m) if u == "target" and m == 3 then markedTarget = true end end
        TalorianTP_CheckAndMark(false)
        assert(markedTarget == true, "38.4a: Masculine consonant genitive 'Спутник Артаса' must match player 'Артас'!")
        _G.UnitName, _G.UnitExists, _G.UnitIsPlayer, _G.UnitGUID = oUN, oUE, oUIP, oUG
        _G.GetNumCompanions, _G.GetCompanionInfo = oGNC, oGCI
        _G.SetRaidTarget, _G.GetRaidTargetIndex = oSRT, oGRT

        -- 38.4b: QNCWrapper 0-arg forwarding (no injected nil!)
        local sc = TTP.serverCtrl
        local seenArgc = -1
        _G.IsMacClient = function(...)
            seenArgc = select("#", ...)
            return false
        end
        sc:EnsureQNCWrapper()
        local isMac = _G.IsMacClient()
        assert(seenArgc == 0 and isMac == false, "38.4b: QNCWrapper must forward 0-arg IsMacClient() with 0 args! got=" .. tostring(seenArgc))

        -- 38.4c: Paragon multi-level jump counts rollover XP even when new xp > prevAbs
        sc.neck.sessionStart = 0; sc.neck.gainedXP = 0; sc.neck.level = 0; sc.neck.xp = 0; sc.neck.nextXP = 0
        sc:UpdateParagonProgress(10, 400, 1000)
        sc:UpdateParagonProgress(11, 600, 1000)
        assert(sc.neck.gainedXP == 1200, "38.4c: Level-up from 10(400/1000) -> 11(600/1000) must add 1200 XP! got=" .. tostring(sc.neck.gainedXP))

        -- 38.4d: GetDefaultPepePresetMask includes perk #1 (+5% Reputation, bit 0) and works when slots==0
        _G.PrimePepe = nil
        sc.pepe.mask = 7 -- bits 0 (perk 1: +5% Rep), 1 (perk 2), 2 (perk 3)
        sc.pepe.slots = 0
        local defM = sc:GetDefaultPepePresetMask("travel")
        assert(math.floor(defM) % 2 == 1 and defM == 7,
            "38.4d: GetDefaultPepePresetMask must include perk #1 (bit 0) and use fallback slots! got=" .. tostring(defM))

        -- 38.4e: Trial of the Crusader (ИК) 10N lockout (diff 1) must NOT lock 10H (diff 3)
        local oGNSI, oGSII = _G.GetNumSavedInstances, _G.GetSavedInstanceInfo
        _G.GetNumSavedInstances = function() return 1 end
        _G.GetSavedInstanceInfo = function() return "Испытание крестоносца", 1, 3600, 1, true, false, 0, true, 10, "10 об" end
        TTP.RefreshRaidLocks()
        assert(TTP.IsInstanceLocked("Испытание крестоносца", 1, true, "WotLK") == true
            and TTP.IsInstanceLocked("Испытание крестоносца", 3, true, "WotLK") == false,
            "38.4e: Trial of the Crusader 10N lockout must NOT bleed into 10H!")
        _G.GetNumSavedInstances, _G.GetSavedInstanceInfo = oGNSI, oGSII

        -- 38.4f: TalorianTP_DeleteAllTalorianMacros protects user's personal T_Tank macro
        local oICL, oGNM, oGMI, oDM = _G.InCombatLockdown, _G.GetNumMacros, _G.GetMacroInfo, _G.DeleteMacro
        _G.InCombatLockdown = function() return false end
        local macros38 = {
            [37] = { "T_ЦЛК", 1, "/run TalorianTP_SetAndGo('ЦЛК')" },
            [38] = { "T_Tank", 1, "/cast Taunt" },
        }
        local del38 = {}
        _G.GetNumMacros = function() return 0, 2 end
        _G.GetMacroInfo = function(i) local m = macros38[i]; if m then return m[1], m[2], m[3] end end
        _G.DeleteMacro = function(i) del38[i] = true end
        local dCnt = TalorianTP_DeleteAllTalorianMacros()
        assert(dCnt == 1 and del38[37] == true and del38[38] == nil,
            "38.4f: DeleteAllTalorianMacros must protect personal T_Tank macro without TalorianTP_ body! cnt=" .. tostring(dCnt))
        _G.InCombatLockdown, _G.GetNumMacros, _G.GetMacroInfo, _G.DeleteMacro = oICL, oGNM, oGMI, oDM

        -- 38.4g: Combat lockdown defers protected SwitchTab/ApplyBlockLayout and flushes on PLAYER_REGEN_ENABLED
        TTP:OpenUI(1)
        _G.InCombatLockdown = function() return true end
        TalorianTP._pendingLayoutRefresh = nil
        _G.TalorianMainFrame:SwitchTab(4)
        assert(TalorianTP._pendingLayoutRefresh == true,
            "38.4g1: SwitchTab during combat must mark _pendingLayoutRefresh instead of mutating protected buttons!")
        _G.InCombatLockdown = function() return false end
        _G._FireEvent("PLAYER_REGEN_ENABLED")
        assert(TalorianTP._pendingLayoutRefresh == nil,
            "38.4g2: PLAYER_REGEN_ENABLED must flush deferred _pendingLayoutRefresh!")
        ''')

    print(f"SUITE 38 FINAL AUDIT BUGFIXES: PASSED (include_talorian={include_talorian})")


def run_suite_39_post_release_audit_tests(include_talorian=True):
    """Suite 39: Regression tests for the 56 post-release audit bugfixes (AP-1..AP-39, TTP-1..TTP-17)."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    files = [
        *ap_toc_rels(),
    ]
    if include_talorian:
        files.extend(ttp_toc_rels(skip_data=True))
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    lua.execute(r'''
    local AP = AttuneParser
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")

    -- 39.1a (AP-1): tonumber((GetNumAuctionItems("list"))) must survive 2-return (batch=1, total=200) without Lua base-200 error
    do
        local oGNAI, oGAIL, oGAII = _G.GetNumAuctionItems, _G.GetAuctionItemLink, _G.GetAuctionItemInfo
        _G.GetNumAuctionItems = function() return 1, 200 end
        _G.GetAuctionItemLink = function() return "|cff1eff00|Hitem:40384:0:0:0:0:0:0:0:80|h[ТестМеч]|h|r" end
        _G.GetAuctionItemInfo = function()
            -- name, texture, count, quality, canUse, level, minBid, minInc, buyoutPrice, bidAmount, highBidder, owner, saleStatus
            return "ТестМеч", "Interface\\Icons\\INV_Sword_04", 1, 4, true, 80, 10000, 1000, 50000, 0, nil, "Seller", 0
        end
        local cands39 = AP:GetActiveAuctionCandidates({ allowNoMeta = true })
        assert(type(cands39) == "table", "39.1a: GetActiveAuctionCandidates must not crash when GetNumAuctionItems returns (1, 200)!")
        _G.GetNumAuctionItems, _G.GetAuctionItemLink, _G.GetAuctionItemInfo = oGNAI, oGAIL, oGAII
    end

    -- 39.1b (AP-4, AP-26): Single-diff Vanilla raid (maxDiffs==1) ignores diffId=4, and dungeon preserves zMeta.isRaid==false
    do
        AP.Data.Zones[999201] = { name = "Огненные Недра Тест", exp = 1, isRaid = true, maxDiffs = 1 }
        AP.Data.ZoneItems[999201] = { 88921 }
        AP.Data.Items[88921] = "4|4|5|4|66|60|1000|1|0|999201|-1|1|7:30,4:25|ТестОН"
        AP.Data.Zones[999202] = { name = "Нексус Тест", exp = 3, isRaid = false }
        AP.Data.ZoneItems[999202] = { 88922 }
        AP.Data.Items[88922] = "3|4|5|4|187|80|1000|1|0|999202|-1|1|7:40,4:35|ТестДанж"
        AP:InvalidateCaches(false)
        local zaVan = AP:GetZoneAnalysis(999201, { diffId = 4, scope = "hero" })
        assert(zaVan and zaVan.modeAvailable ~= false and zaVan.totalPool == 1,
            "39.1b1: Single-diff Vanilla raid must ignore diffId=4! pool=" .. tostring(zaVan and zaVan.totalPool))
        local zaDng = AP:GetZoneAnalysis(999202, { scope = "hero" })
        assert(zaDng and zaDng.isRaid == false,
            "39.1b2: Dungeon GetZoneAnalysis must preserve isRaid==false! got=" .. tostring(zaDng and zaDng.isRaid))
    end

    -- 39.1c (AP-7, AP-27): ASMSG_ATC_ZONE Format 2 preserves base sfx=0 item & stores sfx=15 separately
    do
        AP.serverZoneItems = {}
        AP.serverZoneItemsSfx = {}
        AP.serverAbsorbedItems = {}
        -- Wire format: zid\tclear\te:sfx:q:sl:st:md:pc;...
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_ZONE", "999201\t1\t88921:0:4:5:1:1:0;88921:15:2:5:1:1:100", "WHISPER", "TestHero")
        local baseRec = AP.serverZoneItems[999201] and AP.serverZoneItems[999201][88921]
        local sfxRec = AP.serverZoneItemsSfx[999201] and AP.serverZoneItemsSfx[999201]["88921:15"]
        assert(baseRec and baseRec.suffix == 0 and baseRec.pct == 0 and baseRec.absorbed == false,
            "39.1c1: Base sfx=0 record must NOT be overwritten by suffix 15! pct=" .. tostring(baseRec and baseRec.pct))
        assert(sfxRec and sfxRec.pct == 100 and sfxRec.absorbed == true,
            "39.1c2: Suffix 15 record must be stored in serverZoneItemsSfx!")
        assert(AP.serverAbsorbedItems[88921] == nil,
            "39.1c3: Suffix 15 must NOT mark base eid 88921 as absorbed!")
    end

    -- 39.1d (AP-8): AP:GetItemHyperlink negative suffix sets parts[8]=randProp and parts[9]=uniqueId
    do
        local _, raw39 = AP:GetItemHyperlink(40384, -42)
        local p = {}
        for tok in tostring(raw39 or ""):gmatch("[^:]+") do p[#p + 1] = tok end
        assert(tonumber(p[8]) == -42 and tonumber(p[9]) ~= -42 and tonumber(p[9]) > 0,
            "39.1d: Negative suffix hyperlink must keep parts[8]=-42 and put uniqueId in parts[9]! raw=" .. tostring(raw39))
    end

    -- 39.1e (AP-9): ExtractLiveStatsAndMeta skips Use: trinket proc but parses passive MP5 + Russian dative rating
    do
        local tip = _G.AttuneParserScanTip
        assert(tip, "39.1e: AttuneParserScanTip must exist")
        local oSH, oNL, oGIS = tip.SetHyperlink, tip.NumLines, _G.GetItemStats
        _G.GetItemStats = function() return {} end
        local lines39 = {
            "Тестовый Тринкет",
            "Персональный при получении",
            "Аксессуар",
            "Использование: повышает силу заклинаний на 500 в течение 20 сек.",
            "Если на персонаже: Восстанавливает 25 ед. маны раз в 5 сек.",
            "Если на персонаже: Повышает рейтинг критического удара на 40.",
        }
        tip.SetHyperlink = function(self)
            for idx, txt in ipairs(lines39) do
                _G["AttuneParserScanTipTextLeft" .. idx] = { GetText = function() return txt end }
            end
            self._nl = #lines39
        end
        tip.NumLines = function(self) return self._nl or 0 end
        local ext = AP.ExtractLiveStatsAndMeta(88925, "item:88925:0:0:0:0:0:0:0:80")
        assert(ext and ext.stats, "39.1e: ExtractLiveStatsAndMeta must return stats table")
        assert((ext.stats[45] or 0) == 0, "39.1e1: Use: proc SpellPower +500 must be skipped! got=" .. tostring(ext.stats[45]))
        assert((ext.stats[43] or 0) == 25, "39.1e2: Passive MP5 +25 must be parsed! got=" .. tostring(ext.stats[43]))
        assert((ext.stats[32] or 0) == 40, "39.1e3: Passive Crit Rating +40 must be parsed! got=" .. tostring(ext.stats[32]))
        tip.SetHyperlink, tip.NumLines, _G.GetItemStats = oSH, oNL, oGIS
    end

    -- 39.1f (AP-10): CanHeroAbsorb rejects quality==0 (Poor) and accepts legacy svStats missing eqLoc
    do
        local oGII = _G.GetItemInfo
        _G.GetItemInfo = function(id)
            if id == 88930 or tostring(id):find("88930") then
                return "Серый Меч", "item:88930", 0, 20, 1, "Оружие", "Одноручные мечи", 1, "INVTYPE_WEAPON", ""
            end
            return oGII and oGII(id)
        end
        assert(AP:CanHeroAbsorb(88930) == false, "39.1f1: Poor (quality==0) item must NOT be absorbable!")
        _G.GetItemInfo = oGII

        -- Legacy svStats without eqLoc (invKnown == false) should NOT be falsely rejected
        AP.Data.Items[88931] = nil
        AttuneParserDB = AttuneParserDB or {}
        AttuneParserDB.liveStats = AttuneParserDB.liveStats or {}
        AttuneParserDB.liveStats[88931] = { qual = 3, ilvl = 200, stats = { [7] = 30 } }
        AP.svStats = AttuneParserDB.liveStats
        local okLegacy = AP:CanHeroAbsorb(88931)
        assert(okLegacy == true, "39.1f2: Legacy svStats without eqLoc must not be falsely rejected!")
    end

    -- 39.1g (AP-25): ResolveGuildAttuneBonus preserves AP.mentorWhere.guildPct when tooltip scan returns 0
    do
        local oIG = _G.IsInGuild
        _G.IsInGuild = function() return true end
        AP.mentorWhere = AP.mentorWhere or {}
        AP.mentorWhere.v2 = true
        AP.mentorWhere.guildPct = 10
        local eqP = AP:GetEquippedAttuneProgress()
        assert(eqP and eqP.guildPct == 10 and AP.guildAttuneBonusPct == 10,
            "39.1g: ResolveGuildAttuneBonus must keep mentorWhere.guildPct=10! got=" .. tostring(eqP and eqP.guildPct) .. " global=" .. tostring(AP.guildAttuneBonusPct))
        _G.IsInGuild = oIG
    end

    -- 39.1h (AP-38, AP-39): GetItemOwnedWhere without ownedIndex sees petLootItems; throttled RequestServerSync returns false
    do
        AP.petLootItems[55501] = { itemId = 88940, count = 1, sfx = 0, forgeTier = 0 }
        local ow39, wh39 = AP:GetItemOwnedWhere(88940, 0)
        assert(ow39 == true and wh39 ~= nil, "39.1h1: GetItemOwnedWhere without ownedIndex must detect AP.petLootItems!")
        AP.petLootItems[55501] = nil
        AP:RequestServerSync(true)
        local rThrot = AP:RequestServerSync(false)
        assert(rThrot == false, "39.1h2: Immediate non-forced RequestServerSync must return false when throttled!")
    end

    -- 39.2a (AP-5, AP-20, AP-24): Standalone Instance Explorer handles single-diff raid & AP.InferRuntimeDiffMask
    do
        local dm = AP.InferRuntimeDiffMask(999202, 88922, 187, false, 3)
        assert(type(dm) == "number", "39.2a1: AP.InferRuntimeDiffMask dot call must return number!")
        AP:OpenUI("explorer")
        local pf = _G.AttuneParserFrame
        if pf and pf.OpenInstanceItems then
            pf:OpenInstanceItems(999201, 4)
            local exTab = pf.tabFrames and pf.tabFrames.explorer
            if exTab and exTab._state then
                assert(exTab._state.selZoneId == 999201, "39.2a2: OpenInstanceItems must select zone 999201!")
            end
        end
    end

    -- 39.2b (AP-6): Clicking Top mode button clears AP._runtimeTopMode and applies new mode
    do
        AP._runtimeTopMode = "wednesday"
        AP:SetSetting("topMode", "new")
        AP.serverAttuneLoaded = true
        AP:OpenUI("top")
        local pf = _G.AttuneParserFrame
        local topBox = pf and pf.tabFrames and pf.tabFrames.top
        if topBox and topBox.RefreshData then
            AP._runtimeTopMode = nil
            topBox.RefreshData()
            assert(topBox._activeTopMode == "new", "39.2b: Top tab _activeTopMode must reflect 'new' when _runtimeTopMode cleared! got=" .. tostring(topBox._activeTopMode))
        end
    end

    -- 39.3a (AP-14, AP-30): pendingSpentCopper not double-counted when PLAYER_MONEY fires before ASMSG_AH_R
    do
        local eng = AP.aucEngine
        local curMoney = 10000000 -- 1000g
        local oGM = _G.GetMoney
        _G.GetMoney = function() return curMoney end
        eng.pendingBid = { seq = 900999, buyout = 200000, moneyBefore = curMoney, cand = { key = "88950:0", itemId = 88950, name = "ТестЛот", buyout = 200000, gainNowStats = 10 } }
        eng.pendingSpentCopper = 200000
        -- Server deducts gold via PLAYER_MONEY BEFORE ASMSG_AH_R arrives:
        curMoney = 9800000
        _G._FireEvent("PLAYER_MONEY")
        assert(eng.pendingSpentCopper == 0, "39.3a1: PLAYER_MONEY must reconcile pendingSpentCopper using moneyBefore! got=" .. tostring(eng.pendingSpentCopper))
        eng.pendingBid = nil

        -- 39.3a2: Live BLIZZ_BUY OnUpdate tick with GetNumAuctionItems('list') > 0 (catches missing math_min and clamps unreflected)
        local oAF, oGNAI, oGAII, oGAIL, oPAB = _G.AuctionFrame, _G.GetNumAuctionItems, _G.GetAuctionItemInfo, _G.GetAuctionItemLink, _G.PlaceAuctionBid
        local placedIdx, placedBo = nil, nil
        _G.AuctionFrame = { IsShown = function() return true end }
        _G.GetNumAuctionItems = function(kind) return 2, 2 end
        _G.GetAuctionItemInfo = function(kind, idx)
            if idx == 1 then return "ДругойЛот", nil, 1, 2, 1, 0, 0, 0, 100000, 100000, 0, "OtherSeller", nil, "OtherSeller", 0, 0, 99999 end
            if idx == 2 then return "ТестБлиззЛот", nil, 1, 2, 1, 0, 0, 0, 50000, 50000, 0, "OtherSeller", nil, "OtherSeller", 0, 0, 88951 end
        end
        _G.GetAuctionItemLink = function(kind, idx)
            if idx == 2 then return "|cff1eff00|Hitem:88951:0:0:0:0:0:0:0:80|h[ТестБлиззЛот]|h|r" end
            return "|cff1eff00|Hitem:99999:0:0:0:0:0:0:0:80|h[ДругойЛот]|h|r"
        end
        _G.PlaceAuctionBid = function(kind, idx, bo)
            placedIdx, placedBo = idx, bo
            -- Simulate player receiving extra gold simultaneously so moneyAfter > moneyBefore
            curMoney = curMoney + 100000
        end
        local capturedPending = nil
        local oDCFAdd = DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME.AddMessage = function(self, msg, ...)
                if type(msg) == "string" and msg:find("Куплено:", 1, true) then
                    capturedPending = eng.pendingSpentCopper
                end
                if oDCFAdd then return oDCFAdd(self, msg, ...) end
            end
        end
        eng.state = "BLIZZ_BUY"
        eng.singleMode = true
        eng.singleTargetMax = 100000
        eng.waitUntil = 0
        eng.lastSendAt = 0
        eng.pendingSpentCopper = 0
        eng.buyQueue = {}
        eng.buyPos = 1
        eng.curItem = { itemId = 88951, name = "ТестБлиззЛот", buyout = 50000, isNew = true, randProp = 0, gainNowStats = 5, dedupKey = "88951:0", auctionIndex = 1 }
        _G._TIME = _G._TIME + 5
        for _, fr in ipairs(_G._FRAMES) do
            if fr._scripts and fr._scripts.OnUpdate then
                pcall(fr._scripts.OnUpdate, fr, 0.2)
            end
        end
        assert(eng.state == "BLIZZ_WAIT_RESULT" and eng.pendingBlizzBuy ~= nil and capturedPending == nil,
            "39.3a2b: BLIZZ_BUY must wait in BLIZZ_WAIT_RESULT instead of printing Куплено optimistically!")
        _G._FireEvent("CHAT_MSG_SYSTEM", "Вы выкупили лот ТестБлиззЛот.")
        if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME.AddMessage = oDCFAdd end
        assert(placedIdx == 2 and placedBo == 50000, "39.3a2: BLIZZ_BUY must rescan list and bid on live index 2! got idx=" .. tostring(placedIdx) .. " bo=" .. tostring(placedBo))
        assert(capturedPending == 50000, "39.3a3: unreflected pendingSpentCopper must be clamped to <= bestBo (50000)! got=" .. tostring(capturedPending))
        eng.state = "IDLE"
        eng.singleMode = false
        eng.curItem = nil
        eng.pendingSpentCopper = 0
        _G.AuctionFrame, _G.GetNumAuctionItems, _G.GetAuctionItemInfo, _G.GetAuctionItemLink, _G.PlaceAuctionBid = oAF, oGNAI, oGAII, oGAIL, oPAB
        _G.GetMoney = oGM
    end

    -- 39.3b (AP-15): RunItemBankAutoEquip compares Bag vs IB strictly within the SAME slot
    do
        local SS = AP.serverSync
        local oGII, oGIL, oGCNS, oGCIL, oGCII, oPCI, oCHI, oECI, oCC =
            _G.GetItemInfo, _G.GetInventoryItemLink, _G.GetContainerNumSlots, _G.GetContainerItemLink,
            _G.GetContainerItemInfo, _G.PickupContainerItem, _G.CursorHasItem, _G.EquipCursorItem, _G.ClearCursor
        local oCAIS = _G.CustomAttuneItemStatus
        _G.CustomAttuneItemStatus = function(eid)
            if eid == 88960 or eid == 88961 or eid == 88962 then return false, false, 0, true end
            return true, true, 100, true
        end
        -- 88960 = Head ilvl 264 (IB), 88961 = Head ilvl 200 (Bag), 88962 = Chest ilvl 180 (Bag)
        AP.Data.Items[88960] = "4|4|4|1|264|80|1000|1|0|999202|-1|1|7:90|ШлемИБ"
        AP.Data.Items[88961] = "4|4|4|1|200|80|1000|1|0|999202|-1|1|7:50|ШлемСумка"
        AP.Data.Items[88962] = "4|4|4|5|180|80|1000|1|0|999202|-1|1|7:40|ГрудьСумка"
        _G.GetItemInfo = function(id)
            local s = tostring(id or "")
            if id == 88960 or s:find("88960") then return "ШлемИБ", "item:88960", 4, 264, 80, "Доспехи", "Латы", 1, "INVTYPE_HEAD", "" end
            if id == 88961 or s:find("88961") then return "ШлемСумка", "item:88961", 4, 200, 80, "Доспехи", "Латы", 1, "INVTYPE_HEAD", "" end
            if id == 88962 or s:find("88962") then return "ГрудьСумка", "item:88962", 4, 180, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "" end
            return oGII and oGII(id)
        end
        _G.GetInventoryItemLink = function() return nil end
        local bags39 = { [0] = { [1] = "item:88961:0:0:0:0:0:0:0:80", [2] = "item:88962:0:0:0:0:0:0:0:80" } }
        _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
        _G.GetContainerItemLink = function(b, s) return bags39[b] and bags39[b][s] end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        local picked39 = nil
        _G.ClearCursor = function() picked39 = nil end
        _G.PickupContainerItem = function(b, s) picked39 = bags39[b] and bags39[b][s] end
        _G.CursorHasItem = function() return picked39 ~= nil end
        _G.EquipCursorItem = function() picked39 = nil end
        -- Load Head 88960 into IB
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RESET", "1\t200\t0\t1\t450\t1\t0\t5\t1", "WHISPER", "TestHero")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ITEM", "77701:88960:0:0:0:0:0:0:0:49:100:50:1", "WHISPER", "TestHero")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DONE", "", "WHISPER", "TestHero")
        _G._IN_COMBAT = false
        _G._TIME = (_G._TIME or 100) + 10
        AP:SetSetting("ibEquipFromBags", true)
        AP:SetSetting("ibEquipOrder", "worst")
        local okW, rW, cW = AP:RunItemBankAutoEquip(true)
        assert(okW == true and rW == "equipped_bag" and cW and cW.entry == 88961,
            "39.3b1: worst-first on Head must compare Head Bag (200) vs Head IB (264) and equip 88961! got=" .. tostring(cW and cW.entry) .. " (" .. tostring(rW) .. ")")
        -- Now test best-first: Head IB (264) must beat Head Bag (200)!
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")
        _G._TIME = _G._TIME + 5
        AP:SetSetting("ibEquipOrder", "best")
        local okB, rB, cB = AP:RunItemBankAutoEquip(true)
        assert(okB == true and cB and cB.entry == 88960,
            "39.3b2: best-first on Head must pick Head IB (264) over Head Bag (200)! got=" .. tostring(cB and cB.entry) .. " (" .. tostring(rB) .. ")")
        -- Reverse worst-first (Bag ilvl 264 vs IB ilvl 200): must pick IB (200), catching IsBagPreferredOverIB ternary bug!
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")
        bags39[0][1] = "item:88960:0:0:0:0:0:0:0:80"
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RESET", "1\t200\t0\t1\t450\t1\t0\t5\t1", "WHISPER", "TestHero")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ITEM", "77702:88961:0:0:0:0:0:0:0:49:100:50:1", "WHISPER", "TestHero")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DONE", "", "WHISPER", "TestHero")
        _G._TIME = _G._TIME + 5
        AP:SetSetting("ibEquipOrder", "worst")
        local okWR, rWR, cWR = AP:RunItemBankAutoEquip(true)
        assert(okWR == true and rWR == "equipped" and cWR and cWR.entry == 88961,
            "39.3b3: worst-first with Head Bag (264) vs Head IB (200) must pick IB (200)! got=" .. tostring(cWR and cWR.entry) .. " (" .. tostring(rWR) .. ")")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tequip", "WHISPER", "TestHero")
        _G.GetItemInfo, _G.GetInventoryItemLink, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo =
            oGII, oGIL, oGCNS, oGCIL, oGCII
        _G.PickupContainerItem, _G.CursorHasItem, _G.EquipCursorItem, _G.ClearCursor = oPCI, oCHI, oECI, oCC
        _G.CustomAttuneItemStatus = oCAIS
    end

    -- 39.3c (AP-19): Mor'Kel unowned piece with doneTier==2 must still include base purchase cost (tier 0) + upgrades (2,3)
    do
        local oCAP = _G.CustomAttuneProgress
        local mkProg0 = AP:GetMorKelSetsProgress({ classFilter = "ALL" })
        local sampleItem = mkProg0.groups and mkProg0.groups[1] and mkProg0.groups[1].items and mkProg0.groups[1].items[1]
        if sampleItem and sampleItem.eid then
            local sampleEid = sampleItem.eid
            _G.CustomAttuneProgress = function(eid)
                if eid == sampleEid then return 2, nil, 0, 0 end -- doneTier == 2 (Legendary), NOT Titanic (3)
                return oCAP and oCAP(eid) or -1, nil, 0, 0
            end
            AP:InvalidateItemStatus(sampleEid)
            -- Case 1: Already absorbed tier 2, no physical item required
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RESET", "0\t200\t0\t1\t450\t1\t0\t5\t1", "WHISPER", "TestHero")
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DONE", "", "WHISPER", "TestHero")
            local pUnowned = AP:GetMorKelSetsProgress({ classFilter = "ALL" })
            local itUn = pUnowned.groups[1].items[1]
            -- Case 2: Owned in ItemBank at forge=2 -> only needs tier 3 (apsLeft == 1)
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RESET", "0\t200\t0\t1\t450\t1\t0\t5\t1", "WHISPER", "TestHero")
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ITEM", "77755:" .. sampleEid .. ":0:0:0:0:0:2:0:49:100:50:1", "WHISPER", "TestHero")
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DONE", "", "WHISPER", "TestHero")
            local pOwned = AP:GetMorKelSetsProgress({ classFilter = "ALL" })
            local itOwn = pOwned.groups[1].items[1]
            assert(itUn and itUn.doneTier == 2 and itUn.apsLeft == 1 and itUn.morkelCost.nextStep == 3 and itOwn and itOwn.apsLeft == 1,
                "39.3c: Unowned Mor'Kel piece with doneTier=2 must only need step 3 regardless of ownership! doneTier=" .. tostring(itUn and itUn.doneTier) .. " unowned=" .. tostring(itUn and itUn.apsLeft) .. " owned=" .. tostring(itOwn and itOwn.apsLeft))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RESET", "1\t200\t0\t1\t450\t1\t0\t5\t1", "WHISPER", "TestHero")
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_DONE", "", "WHISPER", "TestHero")
            AP:InvalidateItemStatus(sampleEid)
        end
        _G.CustomAttuneProgress = oCAP
    end

    -- 39.3d (AP-3, AP-11): Valdris ASMSG_IPROG_RESULT st==26 marks vp.skipItem + copies refund lock to eq:invSlot
    do
        local vp = AP.serverSync.valdris
        vp.running = true
        vp.skip = {}
        vp.skipItem = {}
        vp.refundBlocked = {}
        vp.inFlightDo = { key = "0:3", entry = 88970, sfx = 0, from = 1, to = 2, bag = 0, slot = 3, name = "ТестВещь", link = "item:88970:0:0:0:0:0:0:0:80" }
        vp.activeEquippedRestore = { invSlot = 5, entry = 88970, sfx = 0, bag = 0, slot = 3 }
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "26:0:3:88970:1:2:0\tСрок возврата", "WHISPER", "TestHero")
        assert(vp.skipItem["88970:0:1"] == 26,
            "39.3d1: ASMSG_IPROG_RESULT st==26 must mark vp.skipItem['88970:0:1']=26 to stop unequip loop! got=" .. tostring(vp.skipItem["88970:0:1"]))
        assert(vp.refundBlocked["eq:5"] ~= nil,
            "39.3d2: ASMSG_IPROG_RESULT st==26 must also mark eq:5 refund lock for activeEquippedRestore!")
        vp.running = false
        vp.inFlightDo = nil
        vp.activeEquippedRestore = nil
    end

    -- 39.3e (AP-34): forgeMapLoaded==true prevents AP.forgeByEntry[eid] from leaking onto an un-forged slot
    do
        AP.forgeMapLoaded = true
        AP.forgeEquip = {}
        AP.forgeByEntry = { [88975] = 3 }
        local oGIL = _G.GetInventoryItemLink
        _G.GetInventoryItemLink = function(_, s) return (s == 11) and "item:88975:0:0:0:0:0:0:0:80" or nil end
        -- Refreshing forgeEquip[11] = nil means slot 11 has forge 0; AP:GetOwnedUpgradeCandidates should see forge=0, not 3
        local oGII = _G.GetItemInfo
        _G.GetItemInfo = function(id)
            if id == 88975 or tostring(id):find("88975") then return "ТестКольцо", "item:88975", 4, 245, 80, "Доспехи", "Разное", 1, "INVTYPE_FINGER", "" end
            return oGII and oGII(id)
        end
        local oCAIS = _G.CustomAttuneItemStatus
        _G.CustomAttuneItemStatus = function(eid, forge)
            if eid == 88975 and (forge or 0) == 0 then return true, false, 100, true end
            return false, false, 0, true
        end
        AP.serverAbsorbedItems[88975] = true -- doneTier == 0 (Normal already absorbed)
        AP:InvalidateItemStatus(88975)
        local upgsNo = AP:GetOwnedUpgradeCandidates(nil, false)
        for _, u in ipairs(upgsNo or {}) do
            assert(not (u.itemId == 88975 and u.where == "equip"),
                "39.3e1: With forgeMapLoaded==true, un-forged slot must NOT leak forgeByEntry=3 into ready upgrades!")
        end
        local upgsAll = AP:GetOwnedUpgradeCandidates(nil, true)
        local found39e = nil
        for _, u in ipairs(upgsAll or {}) do
            if u.itemId == 88975 and u.where == "equip" then found39e = u; break end
        end
        assert(found39e and found39e.instanceTier == 0,
            "39.3e2: With forgeMapLoaded==true, un-forged equipped slot must report instanceTier=0, not leaked forgeByEntry=3! got=" .. tostring(found39e and found39e.instanceTier))
        AP.serverAbsorbedItems[88975] = nil
        AP.forgeByEntry[88975] = nil
        _G.GetInventoryItemLink, _G.GetItemInfo, _G.CustomAttuneItemStatus = oGIL, oGII, oCAIS
    end
    ''')

    if include_talorian:
        lua.execute(r'''
        local TTP = TalorianTP
        local sc = TTP.serverCtrl
        _G._FireEvent("ADDON_LOADED", "TalorianTP")
        _G._FireEvent("PLAYER_LOGIN")

        -- 39.4a (TTP-1): UISpecialFrames strips TalorianMainFrame in combat & restores on PLAYER_REGEN_ENABLED; CloseUI/OpenUI defer cleanly
        do
            local oICL = _G.InCombatLockdown
            _G.InCombatLockdown = function() return false end
            TTP:OpenUI(1)
            local function hasMainSpecial()
                for _, nm in ipairs(_G.UISpecialFrames or {}) do
                    if nm == "TalorianMainFrame" then return true end
                end
                return false
            end
            assert(hasMainSpecial() == true, "39.4a1: TalorianMainFrame must be in UISpecialFrames out of combat!")
            _G.InCombatLockdown = function() return true end
            _G._FireEvent("PLAYER_REGEN_DISABLED")
            assert(hasMainSpecial() == false, "39.4a2: PLAYER_REGEN_DISABLED must strip TalorianMainFrame from UISpecialFrames!")
            assert(TTP:CloseUI() == false and TTP._pendingCloseUI == true, "39.4a3: CloseUI in combat must defer via _pendingCloseUI!")
            _G.InCombatLockdown = function() return false end
            _G._FireEvent("PLAYER_REGEN_ENABLED")
            assert(hasMainSpecial() == true, "39.4a4: PLAYER_REGEN_ENABLED must restore TalorianMainFrame in UISpecialFrames!")
            assert(not _G.TalorianMainFrame:IsShown(), "39.4a5: PLAYER_REGEN_ENABLED must flush deferred _pendingCloseUI!")
            -- Now test deferred OpenUI in combat
            _G.InCombatLockdown = function() return true end
            TTP:OpenUI(2)
            assert(TTP._pendingOpenUI == 2 and not _G.TalorianMainFrame:IsShown(), "39.4a6: OpenUI in combat must defer via _pendingOpenUI!")
            _G.InCombatLockdown = function() return false end
            _G._FireEvent("PLAYER_REGEN_ENABLED")
            assert(_G.TalorianMainFrame:IsShown(), "39.4a7: PLAYER_REGEN_ENABLED must flush deferred _pendingOpenUI!")
            TTP:CloseUI()
            _G.InCombatLockdown = oICL
        end

        -- 39.4b (TTP-4): IsInstanceLocked must NOT bleed "Око Вечности" <-> "Око" or "Нексус" <-> "Окулус"
        do
            local oGNSI, oGSII = _G.GetNumSavedInstances, _G.GetSavedInstanceInfo
            _G.GetNumSavedInstances = function() return 2 end
            _G.GetSavedInstanceInfo = function(i)
                if i == 1 then return "Око Вечности", 1, 3600, 1, true, false, 0, true, 10, "10 об" end
                if i == 2 then return "Нексус", 2, 3600, 2, true, false, 0, false, 5, "Гер" end
            end
            TTP.RefreshRaidLocks()
            assert(TTP.IsInstanceLocked("Око Вечности", 1, true, "WotLK") == true, "39.4b1: Око Вечности must be locked!")
            assert(TTP.IsInstanceLocked("Око", nil, true, "TBC", { "Крепость Бурь", "The Eye" }) == false,
                "39.4b2: Око Вечности lock must NOT bleed into TBC 'Око' (Tempest Keep)!")
            assert(TTP.IsInstanceLocked("Окулус", 2, false, "WotLK") == false,
                "39.4b3: Нексус lock must NOT bleed into Окулус!")
            _G.GetNumSavedInstances, _G.GetSavedInstanceInfo = oGNSI, oGSII
        end

        -- 39.4c (TTP-7): ToggleRetinueCompanion(2) when Kladbosha is out & Talorian is NOT out must NOT mark manualDismissed[2]
        do
            local oGNC, oGCI, oCC = _G.GetNumCompanions, _G.GetCompanionInfo, _G.CallCompanion
            _G.GetNumCompanions = function() return 2 end
            _G.GetCompanionInfo = function(kind, idx)
                if idx == 1 then return 500031, "Талориан", 91200, "", 0 end
                if idx == 2 then return 500032, "Кладбоша", 92026, "", 1 end
            end
            _G.CallCompanion = function() end
            TTP._comp.critterCache = nil
            TTP._comp.manualDismissed = {}
            sc.ret.loaded = true; sc.ret.hasNear = true; sc.ret.near = { [2] = false, [3] = true }
            local okT = TTP.ToggleRetinueCompanion(2)
            assert(okT == true and TTP._comp.manualDismissed[2] == nil,
                "39.4c: ToggleRetinueCompanion(2) when Talorian is NOT out must not mark manualDismissed[2]!")
            _G.GetNumCompanions, _G.GetCompanionInfo, _G.CallCompanion = oGNC, oGCI, oCC
        end

        -- 39.4d (TTP-8): IsCompanionReadyToCall checks FeignDeath, Falling, Food/Shadowmeld, enable==0; UI_ERROR_MESSAGE exponential backoff
        do
            local oFD, oFall, oUB, oGCC = _G.UnitIsFeignDeath, _G.IsFalling, _G.UnitBuff, _G.GetCompanionCooldown
            _G.UnitIsFeignDeath = function() return true end
            assert(TTP.IsCompanionReadyToCall(1, 91200) == false, "39.4d1: FeignDeath must block companion summon!")
            _G.UnitIsFeignDeath = function() return false end
            _G.IsFalling = function() return true end
            assert(TTP.IsCompanionReadyToCall(1, 91200) == false, "39.4d2: IsFalling must block companion summon!")
            _G.IsFalling = function() return false end
            _G.UnitBuff = function(_, idx) if idx == 1 then return "Еда", nil, nil, nil, nil, nil, nil, nil, nil, nil, 430 end end
            assert(TTP.IsCompanionReadyToCall(1, 91200) == false, "39.4d3: Food buff must block companion summon!")
            _G.UnitBuff = function() return nil end
            _G.GetCompanionCooldown = function() return 0, 0, 0 end
            assert(TTP.IsCompanionReadyToCall(1, 91200) == false, "39.4d4: GetCompanionCooldown enable==0 must block summon!")
            _G.UnitIsFeignDeath, _G.IsFalling, _G.UnitBuff, _G.GetCompanionCooldown = oFD, oFall, oUB, oGCC

            -- Exponential backoff on UI_ERROR_MESSAGE within 1.4s
            local baseT = _G._TIME or 500
            TTP._comp.errorStreak = 0
            TTP._comp.errorBackoffUntil = 0
            TTP._comp.lastCalledAt = baseT
            _G._TIME = baseT + 1.2
            _G._FireEvent("UI_ERROR_MESSAGE", "Нельзя сделать это сейчас")
            assert(TTP._comp.errorStreak == 1 and math.abs(TTP._comp.errorBackoffUntil - (_G._TIME + 15.0)) < 0.01,
                "39.4d5: 1st UI_ERROR_MESSAGE within 1.5s must set 15s backoff!")
            TTP._comp.lastCalledAt = _G._TIME
            _G._TIME = _G._TIME + 0.5
            _G._FireEvent("UI_ERROR_MESSAGE", "Нельзя сделать это сейчас")
            assert(TTP._comp.errorStreak == 2 and math.abs(TTP._comp.errorBackoffUntil - (_G._TIME + 60.0)) < 0.01,
                "39.4d6: 2nd UI_ERROR_MESSAGE must set 60s backoff!")
            TTP._comp.lastCalledAt = _G._TIME
            _G._TIME = _G._TIME + 0.5
            _G._FireEvent("UI_ERROR_MESSAGE", "Нельзя сделать это сейчас")
            assert(TTP._comp.errorStreak == 3 and math.abs(TTP._comp.errorBackoffUntil - (_G._TIME + 600.0)) < 0.01,
                "39.4d7: 3rd UI_ERROR_MESSAGE must set 600s backoff!")
        end

        -- 39.4e (TTP-9): 3-letter Russian name "Аня" -> "Спутник Ани" + ASMSG_COMPNAME updates customTalorianName & macro
        do
            local oUN, oUE, oUIP, oUG, oSRT, oGRT = _G.UnitName, _G.UnitExists, _G.UnitIsPlayer, _G.UnitGUID, _G.SetRaidTarget, _G.GetRaidTargetIndex
            _G.UnitName = function(u) return (u == "player") and "Аня" or ((u == "target") and "Талориан" or (oUN and oUN(u))) end
            _G.UnitExists = function(u) return u == "target" end
            _G.UnitIsPlayer = function() return false end
            _G.UnitGUID = function(u) return u == "target" and "0xF13007A13F000001" or "0x0000000000000001" end
            local tip = _G.TalorianUnitScanTooltip or CreateFrame("GameTooltip", "TalorianUnitScanTooltip", UIParent, "GameTooltipTemplate")
            tip.SetUnit = function(self)
                _G.TalorianUnitScanTooltipTextLeft2 = { GetText = function() return "<Спутник Ани>" end }
                self._nl = 2
            end
            tip.NumLines = function(self) return self._nl or 0 end
            local marked39 = false
            _G.GetRaidTargetIndex = function() return nil end
            _G.SetRaidTarget = function(u, m) if u == "target" and m == 3 then marked39 = true end end
            TalorianTP_CheckAndMark(false)
            assert(marked39 == true, "39.4e1: 3-letter Russian name 'Аня' must match '<Спутник Ани>'!")
            _G.UnitName, _G.UnitExists, _G.UnitIsPlayer, _G.UnitGUID, _G.SetRaidTarget, _G.GetRaidTargetIndex = oUN, oUE, oUIP, oUG, oSRT, oGRT

            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_COMPNAME", "OK\t500031\tВерныйДруг", "WHISPER", "TestHero")
            assert(TalorianTP_DB.customTalorianName == "ВерныйДруг", "39.4e2: ASMSG_COMPNAME must save customTalorianName!")
            local sec = TalorianTP_EnsureSecureExecButton()
            local mac = sec and sec:GetAttribute("macrotext") or ""
            assert(mac:find("/targetexact [nocombat] ВерныйДруг", 1, true), "39.4e3: Secure macro must target renamed customTalorianName! got=" .. tostring(mac))
            TalorianTP_DB.customTalorianName = nil
        end

        -- 39.4f (TTP-10): All-zero ASMSG_NECK_INFO before ASMSG_PARAGON_DATA_RESPONSE must NOT explode ratePerHr
        do
            sc.neck = { level = 0, xp = 0, nextXP = 0, maxLvl = 1000, bonusPct = 0, sessionStart = 0, gainedXP = 0, prevAbs = nil, ratePerHr = 0, etaSec = 0, isParagonHT = false }
            local oSD = _G.serverData
            _G.serverData = nil
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_NECK_INFO", "0:0:0:0:0", "WHISPER", "TestHero")
            assert(sc.neck.sessionStart == 0, "39.4f1: All-zero ASMSG_NECK_INFO must be ignored!")
            _G._TIME = (_G._TIME or 600) + 0.5
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PARAGON_DATA_RESPONSE", "level:120;experience:5000;expMax:100000", "WHISPER", "TestHero")
            assert(sc.neck.level == 120 and sc.neck.gainedXP == 0 and sc.neck.ratePerHr == 0,
                "39.4f2: First Paragon packet must start baseline at level 120 with 0 gainedXP! rate=" .. tostring(sc.neck.ratePerHr))
            _G.serverData = oSD
        end

        -- 39.4g (TTP-11): Trailing ASMSG_PRIMEMTR within 3s after PLAYER_REGEN_ENABLED keeps encounter totalDmg
        do
            local oUG = _G.UnitGUID
            _G.UnitGUID = function() return "0x0000000000001234" end
            _G._TIME = (_G._TIME or 700) + 10
            _G._FireEvent("PLAYER_REGEN_DISABLED")
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PRIMEMTR", "0x0000000000001234\t0\t10000", "WHISPER", "TestHero")
            _G._TIME = _G._TIME + 2.0
            _G._FireEvent("PLAYER_REGEN_ENABLED")
            _G._TIME = _G._TIME + 1.2
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PRIMEMTR", "0x0000000000001234\t0\t2500", "WHISPER", "TestHero")
            assert(sc.mtr.totalDmg == 12500, "39.4g: Trailing ASMSG_PRIMEMTR 1.2s post-combat must accumulate (12500), not reset! got=" .. tostring(sc.mtr.totalDmg))
            _G.UnitGUID = oUG
        end

        -- 39.4h (TTP-12): Auto-Pepe merchant per-char restore, merchantOpen flag, wasOff==false preservation & reload safety
        do
            _G.PrimePepe = nil
            local db = TalorianTP_DB.serverCtrl
            db.autoPepeMerchant = true
            sc.pepe.mask = 65535
            sc.pepe.slots = 3
            sc.pepe.cur = 2
            sc.pepe.sel = 14 -- original travel perks
            sc.pepe.lastMerchSwap = nil
            sc.pepe.lastMerchWasOff = nil
            sc.pepe.merchantOpen = false
            _G._FireEvent("MERCHANT_SHOW")
            local ck = db._charKey
            assert(sc.pepe.merchantOpen == true and db.pendingMerchRestoreByChar[ck] and db.pendingMerchRestoreByChar[ck].mask == 14 and db.pendingMerchRestoreByChar[ck].wasOff == false,
                "39.4h1: MERCHANT_SHOW must store per-char pendingMerchRestoreByChar with mask=14, wasOff=false!")
            -- ASMSG_PEPE_STATE while merchantOpen==true (even if MerchantFrame is nil/hidden!) must NOT prematurely restore!
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PEPE_STATE", "2 65535 16 3", "WHISPER", "TestHero")
            assert(sc.pepe.lastMerchSwap == 14, "39.4h2: ASMSG_PEPE_STATE must NOT restore while merchantOpen==true!")
            -- Simulate /reload while still at merchant (lastMerchSwap cleared, pendingMerchRestoreByChar[ck] survives with mask=14)
            sc.pepe.lastMerchSwap = nil
            sc.pepe.sel = 16 -- currently wearing merchant perks
            _G._FireEvent("MERCHANT_SHOW")
            assert(sc.pepe.lastMerchSwap == 14, "39.4h3: Re-opening merchant after /reload must preserve original mask=14 instead of overwriting with 16!")
            -- Make sure lastMerchWasOff==false does NOT fall through to pend.wasOff==true
            db.pendingMerchRestoreByChar[ck].wasOff = true
            sc.pepe.lastMerchWasOff = false
            _G._FireEvent("MERCHANT_CLOSED")
            assert(sc.pepe.lastMerchSwap == 14 and sc.pepe.sel == 16)
            for i=1,16 do _G._TickAll(0.1) end
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PEPE_STATE", "2 65535 14 5", "WHISPER", "TestHero")
            assert(sc.pepe.merchantOpen == false and sc.pepe.cur == 2 and sc.pepe.sel == 14,
                "39.4h4: MERCHANT_CLOSED must restore mask=14 and keep Pepe summoned when lastMerchWasOff==false! cur=" .. tostring(sc.pepe.cur) .. " sel=" .. tostring(sc.pepe.sel))
            db.autoPepeMerchant = false
        end

        -- 39.4i (TTP-15, TTP-16, TTP-17): 0-copper deposit rejected, AoE loot false+CVar1 toggles to true, Mythic solo-only + PLAYER_DIFFICULTY_CHANGED
        do
            local oGM = _G.GetMoney
            _G.GetMoney = function() return 0 end
            sc.gv.lastOpAt = 0
            local okDep0 = sc:GoldVaultTransfer("dep", 10000)
            assert(okDep0 == false, "39.4i1: GoldVaultTransfer('dep', 10000) must fail when GetMoney()==0!")
            _G.GetMoney = oGM

            local oGCV = _G.GetCVar
            local sentAoE = nil
            local oSAM = _G.SendAddonMessage
            _G.SendAddonMessage = function(p, b, ...)
                if p == "ACMSG_AOE_LOOT_TOGGLE" then sentAoE = b end
                return oSAM and oSAM(p, b, ...)
            end
            _G.GetCVar = function(k) return (k == "aoeLootEnabled") and "1" or (oGCV and oGCV(k)) end
            _FireEvent("CHAT_MSG_ADDON", "ASMSG_AOE_LOOT_TOGGLE", "0", "WHISPER", "TestHero")
            sc:ToggleAoELoot()
            assert(sc.dung.aoeLoot == true and sentAoE == "1",
                "39.4i2: ToggleAoELoot from aoeLoot=false with CVar='1' must toggle to true and send '1'! got=" .. tostring(sentAoE))
            _G.GetCVar, _G.SendAddonMessage = oGCV, oSAM

            local oGNP, oGNR, oGDD = _G.GetNumPartyMembers, _G.GetNumRaidMembers, _G.GetDungeonDifficulty
            sc.dung.mythic = false
            _G.GetNumRaidMembers = function() return 0 end
            _G.GetNumPartyMembers = function() return 1 end
            assert(sc:ToggleMythic() == false and sc.dung.mythic == false,
                "39.4i3: ToggleMythic must reject enabling Mythic while in a party (solo-only)!")
            _G.GetDungeonDifficulty = function() return 3 end
            _G._FireEvent("PLAYER_DIFFICULTY_CHANGED")
            assert(sc.dung.mythic == true, "39.4i4: PLAYER_DIFFICULTY_CHANGED must sync SC.dung.mythic from GetDungeonDifficulty()!")
            _G.GetNumPartyMembers, _G.GetNumRaidMembers, _G.GetDungeonDifficulty = oGNP, oGNR, oGDD
        end
        ''')

    print(f"SUITE 39 POST-RELEASE AUDIT BUGFIXES: PASSED (include_talorian={include_talorian})")


def run_suite_40_full_module_audit_tests(include_talorian=True):
    """Suite 40: Regression tests for the full 13-module gemini_decide audit fixes."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(WOW_SHIM)
    files = [*ap_toc_rels()]
    if include_talorian:
        files.extend(ttp_toc_rels(skip_data=True))
    for rel in files:
        p = resolve_addon_path(rel)
        with open(p, "r", encoding="utf-8") as fh:
            lua.execute(fh.read())

    lua.execute(r'''
    local AP = AttuneParser
    _G._FireEvent("ADDON_LOADED", "AttuneParser")
    _G._FireEvent("PLAYER_LOGIN")

    -- 40.1: Skin idempotency (StyleInput, WireEditBox, AttachScroll delta==0)
    do
        local PS = AP.Skin
        local wrap = CreateFrame("Frame", nil, UIParent)
        PS.StyleInput(wrap)
        local bg1 = wrap._psInBg
        PS.StyleInput(wrap)
        assert(wrap._psInBg == bg1, "40.1a: StyleInput called twice must not recreate _psInBg!")

        local eb = CreateFrame("EditBox", nil, wrap)
        local focusCalls = 0
        eb:HookScript("OnEditFocusGained", function() focusCalls = focusCalls + 1 end)
        PS.WireEditBox(eb, wrap)
        PS.WireEditBox(eb, wrap)
        assert(eb._psFocusHooked == true, "40.1b: WireEditBox must set _psFocusHooked guard!")

        local scHost = CreateFrame("Frame", nil, UIParent)
        scHost:SetSize(200, 120)
        local sf = PS.AttachScroll(scHost, 120, 24, 5, function() end)
        sf:SetTotal(20)
        sf.offset = 5
        assert(sf and sf._scripts and sf._scripts.OnMouseWheel, "40.1c: AttachScroll must wire OnMouseWheel")
        sf._scripts.OnMouseWheel(sf, 0)
        assert(sf.offset == 5, "40.1d: OnMouseWheel with delta==0 must not shift offset! got=" .. tostring(sf.offset))
        sf._scripts.OnMouseWheel(sf, -1)
        assert(sf.offset > 5, "40.1e: OnMouseWheel delta=-1 must advance offset! got=" .. tostring(sf.offset))
    end

    -- 40.2: Integrations OpenEncounterJournal & ToggleEncounterJournal combat guard
    do
        local oICL = _G.InCombatLockdown
        local oLoad = _G.EncounterJournal_LoadUI
        local oToggle = _G.ToggleEncounterJournal
        local called = 0
        _G.InCombatLockdown = function() return true end
        _G.EncounterJournal_LoadUI = function() called = called + 1 end
        _G.ToggleEncounterJournal = function() called = called + 1 end
        assert(AP:OpenEncounterJournal(4812) == false, "40.2a: OpenEncounterJournal must refuse in combat!")
        assert(AP:ToggleEncounterJournal() == false, "40.2b: ToggleEncounterJournal must refuse in combat!")
        assert(called == 0, "40.2c: EJ Blizzard UI functions must not be called in combat! called=" .. tostring(called))
        _G.InCombatLockdown, _G.EncounterJournal_LoadUI, _G.ToggleEncounterJournal = oICL, oLoad, oToggle
    end

    -- 40.3: ServerSync SetAutoAbsorbGroupBit / SetAutoAbsorbQualBit safe when AP.autoSwap == nil
    do
        local prevSwap = AP.autoSwap
        AP.autoSwap = nil
        local ok1 = pcall(function() AP:SetAutoAbsorbGroupBit(1, true) end)
        local ok2 = pcall(function() AP:SetAutoAbsorbQualBit(2, true) end)
        assert(ok1 and ok2 and type(AP.autoSwap) == "table",
            "40.3a: SetAutoAbsorbGroupBit/QualBit must not crash when AP.autoSwap is nil!")
        AP.autoSwap = prevSwap
    end

    -- 40.4: AttuneParser Core ParseItemRecord string eid coercion & sid=1/1000 exclusion + HasBitMask(m, 0)
    do
        assert(AP.HasBitMask(255, 0) == false, "40.4a: HasBitMask(mask, 0) must return false!")
        assert(AP.ParseItemRecord("not_a_number") == nil, "40.4b: ParseItemRecord non-numeric eid must return nil!")
        AP.Data.Items[999401] = "2|7|13|4|251|80|0|1|1|4812|-1|0|1:500,4:60,7:40,1000:250|AuditTestBlade"
        AP._mem.itemMetaCache[999401] = nil
        local rec = AP.ParseItemRecord("999401")
        assert(rec and rec.id == 999401 and rec.coreSum == 100,
            "40.4c: ParseItemRecord('999401') must coerce eid and exclude sid=1/1000 from coreSum (expected 100)! got=" .. tostring(rec and rec.coreSum))
        AP.Data.Items[999401] = nil
        AP._mem.itemMetaCache[999401] = nil
    end

    -- 40.5: Valdris PickBagItemForValdris combat lockdown guard
    do
        local oICL, oPCI = _G.InCombatLockdown, _G.PickupContainerItem
        local picked = 0
        _G.InCombatLockdown = function() return true end
        _G.PickupContainerItem = function() picked = picked + 1 end
        local okV, msgV = AP:PickBagItemForValdris(0, 1)
        assert(okV == false and picked == 0, "40.5a: PickBagItemForValdris must refuse in combat without PickupContainerItem!")
        _G.InCombatLockdown, _G.PickupContainerItem = oICL, oPCI
    end

    -- 40.6: AttuneParser_UI minimap button OnHide resets drag state & OnUpdate
    do
        local mm = _G.AttuneParserMinimapButton
        assert(mm and mm._scripts and mm._scripts.OnDragStart and mm._scripts.OnHide,
            "40.6a: AttuneParserMinimapButton must have OnDragStart and OnHide scripts!")
        mm._scripts.OnDragStart(mm)
        assert(mm._scripts.OnUpdate ~= nil, "40.6b: OnDragStart must enable drag OnUpdate")
        mm._scripts.OnHide(mm)
        assert(mm._scripts.OnUpdate == nil,
            "40.6c: OnHide must clear OnUpdate to prevent stuck drag!")
        if _G.AttuneParserFrame then _G.AttuneParserFrame:Hide() end
        mm._scripts.OnClick(mm, "LeftButton")
        assert(_G.AttuneParserFrame and _G.AttuneParserFrame:IsShown(),
            "40.6d: OnHide must reset upvalue isDragging so subsequent LeftButton click opens UI!")
    end

    -- 40.8a (Post-cleanliness): AP.IsCombatLocked() vs AP.IsInCombat() during PLAYER_REGEN_ENABLED 1-frame settle & PS.BD_* constants
    do
        assert(type(AP.Skin.BD_SOLID_1) == "table" and type(AP.Skin.BD_FILL) == "table" and type(AP.Skin.BD_EDGE_1) == "table",
            "40.8a1: AP.Skin must export reusable BD_SOLID_1/BD_FILL/BD_EDGE_1 backdrop constants!")
        local oICL, oUAC = _G.InCombatLockdown, _G.UnitAffectingCombat
        _G.InCombatLockdown = function() return false end
        _G.UnitAffectingCombat = function() return true end
        assert(AP.IsCombatLocked() == false and AP.IsInCombat() == true,
            "40.8a2: When InCombatLockdown()=false & UnitAffectingCombat()=true, IsCombatLocked must be false while IsInCombat is true!")
        assert(AP:RequestServerSync(true) == true,
            "40.8a3: RequestServerSync must not block on PLAYER_REGEN_ENABLED when only UnitAffectingCombat is still settling!")
        _G.InCombatLockdown, _G.UnitAffectingCombat = oICL, oUAC
    end

    -- 40.9a (Option 2 deep refactor): MakeText, dynamic Chat/Print, SRV_HANDLERS shard/IB dispatch, TopTab scroll reset, SyncTab refresh
    do
        local tmpF = CreateFrame("Frame", nil, UIParent)
        local fs = AP.Skin.MakeText(tmpF, "B", 12)
        assert(fs ~= nil, "40.9a1: AP.Skin.MakeText must return FontString")
        local captured = {}
        local origAM = DEFAULT_CHAT_FRAME.AddMessage
        DEFAULT_CHAT_FRAME.AddMessage = function(_, m) captured[#captured + 1] = tostring(m or "") end
        AP.Print("hello_opt2")
        DEFAULT_CHAT_FRAME.AddMessage = origAM
        assert(#captured == 1 and captured[1]:find("AttuneParser", 1, true) and captured[1]:find("hello_opt2", 1, true),
            "40.9a2: AP.Print must route dynamically through DEFAULT_CHAT_FRAME:AddMessage with prefix!")

        -- SRV_HANDLERS shard GUID normalization + removal
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_DSP_SHARD", "ABCD1234\t2", "WHISPER", UnitName("player"))
        assert(AP.serverSync.dsp.shards["0xabcd1234"] and AP.serverSync.dsp.shards["0xabcd1234"].kind == 2,
            "40.9a3: ASMSG_DSP_SHARD must normalize bare hex GUID to 0x-prefixed lowercase!")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_DSP_SHARDX", "0xABCD1234\t0", "WHISPER", UnitName("player"))
        assert(AP.serverSync.dsp.shards["0xabcd1234"] == nil,
            "40.9a4: ASMSG_DSP_SHARDX must clear normalized shard GUID!")

        -- TopTab scroll reset & ServerSyncTab RefreshData
        AP.serverAttuneLoaded = true
        AP:OpenUI("top")
        local mf = _G.AttuneParserFrame
        local topBox = mf and mf.tabPanels and mf.tabPanels.top
        assert(topBox and topBox.sf and type(topBox.RefreshData) == "function", "40.9a5: TopTab must expose box.sf and RefreshData")
        AP:SetSetting("topMode", "new")
        topBox.RefreshData()
        topBox.sf.offset = 5
        local fb = topBox._children and topBox._children[1]
        if fb and fb._children then
            for _, ch in ipairs(fb._children) do
                if ch.label and ch.label._text == "Ковка -> 90%" and ch._scripts and ch._scripts.OnClick then
                    ch._scripts.OnClick(ch, "LeftButton")
                    assert(topBox.sf.offset == 0, "40.9a6: Switching top mode must reset box.sf.offset to 0! got=" .. tostring(topBox.sf.offset))
                    break
                end
            end
        end
        AP:SetSetting("topMode", "new")
        AP:OpenUI("server")
        local srvBox = mf and mf.tabPanels and mf.tabPanels.server
        assert(srvBox and type(srvBox.RefreshData) == "function" and type(srvBox.RelayoutColumns) == "function",
            "40.9a7: ServerSyncTab must build cleanly and expose RefreshData/RelayoutColumns")
        srvBox.RefreshData()
    end

    -- 40.10 (User feedback): PrintItemBankSplitPlan item links + Valdris locked-slot wait, stale-forge key fix & anti-swap-loop guard
    do
        -- 40.10a: PrintItemBankSplitPlan outputs clickable item links, forge tier tags, and counts
        local prevItems = AP.serverSync.ib.items
        local prevFull = AP.serverSync.ib.fullLoaded
        local prevSkill = AP.serverSync.ib.dspSkill
        local prevFnSrv = _G.CustomAttuneItemStatus
        local prevGII = _G.GetItemInfo
        local prevAM = DEFAULT_CHAT_FRAME.AddMessage
        AP.serverSync.ib.items = {
            { guid = 9101, entry = 50730, suffix = 0, forge = 3, dsp = 400, link = "item:50730:0:0:0:0:0:0:0:80" },
            { guid = 9102, entry = 50730, suffix = 0, forge = 3, dsp = 400, link = "item:50730:0:0:0:0:0:0:0:80" },
            { guid = 9103, entry = 50603, suffix = 0, forge = 1, dsp = 400, link = "item:50603:0:0:0:0:0:0:0:80" },
        }
        AP.serverSync.ib.fullLoaded = true
        AP.serverSync.ib.dspSkill = 450
        _G.CustomAttuneItemStatus = function(eid, forge)
            -- Both items already absorbed to titanic (completed) so all copies are split-eligible
            return true, false, 100, true
        end
        _G.GetItemInfo = function(arg)
            local id = tonumber(tostring(arg):match("item:(%d+)") or arg)
            if id == 50730 then return "Глоренцельг", "|cffa335ee|Hitem:50730|h[Глоренцельг]|h|r", 4, 284, 80, "Оружие", "Мечи", 1, "INVTYPE_2HWEAPON" end
            if id == 50603 then return "Создатель склепов", "|cffa335ee|Hitem:50603|h[Создатель склепов]|h|r", 4, 277, 80, "Оружие", "Дробящее", 1, "INVTYPE_2HWEAPON" end
            if prevGII then return prevGII(arg) end
        end
        local lines = {}
        DEFAULT_CHAT_FRAME.AddMessage = function(_, m) lines[#lines + 1] = tostring(m or "") end
        AP:PrintItemBankSplitPlan(true, 25, false)
        DEFAULT_CHAT_FRAME.AddMessage = prevAM
        AP.serverSync.ib.items = prevItems
        AP.serverSync.ib.fullLoaded = prevFull
        AP.serverSync.ib.dspSkill = prevSkill
        _G.CustomAttuneItemStatus = prevFnSrv
        _G.GetItemInfo = prevGII
        local joined = table.concat(lines, "\n")
        assert(joined:find("К разбору готово: 3 шт.", 1, true), "40.10a1: PrintItemBankSplitPlan must print summary header! got=" .. joined)
        assert(joined:find("[Глоренцельг]", 1, true) and joined:find("[Титан]", 1, true) and joined:find("x2", 1, true),
            "40.10a2: PrintItemBankSplitPlan must list clickable item link, forge tag, and x2 count! got=" .. joined)
        assert(joined:find("[Создатель склепов]", 1, true) and joined:find("[Эпик]", 1, true),
            "40.10a3: PrintItemBankSplitPlan must list second group item with [Эпик] tag! got=" .. joined)

        -- 40.10b + 40.10c + 40.10d: Valdris locked-slot wait, ASMSG_IPROG_INFO stale-tier actualKey fix, and anti-swap-loop guard
        local oIPF = _G.ItemProgressFrame
        local oGNS, oGIL, oGCII = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo
        local oGII2, oCAS2 = _G.GetItemInfo, _G.CustomAttuneItemStatus
        local oSSM = _G.SendServerMessage
        local sentMsgs = {}
        _G.ItemProgressFrame = { IsShown = function() return true end }
        _G.SendServerMessage = function(pfx, body) sentMsgs[#sentMsgs + 1] = pfx .. "|" .. tostring(body or ""); return true end
        local bagLink = "|cffa335ee|Hitem:50603:0:0:0:0:0:0:0:80|h[Создатель склепов]|h|r"
        local slotLocked = true
        _G.GetContainerNumSlots = function(b) return b == 0 and 4 or 0 end
        _G.GetContainerItemLink = function(b, s) if b == 0 and s == 1 then return bagLink end end
        _G.GetContainerItemInfo = function(b, s) if b == 0 and s == 1 then return "tex", 1, slotLocked, 4, false, false, bagLink end end
        _G.GetItemInfo = function(arg)
            local id = tonumber(tostring(arg):match("item:(%d+)") or arg)
            if id == 50603 then return "Создатель склепов", bagLink, 4, 277, 80, "Оружие", "Дробящее", 1, "INVTYPE_2HWEAPON" end
            if oGII2 then return oGII2(arg) end
        end
        _G.CustomAttuneItemStatus = function(eid, forge)
            if eid == 50603 then return (forge <= 2), false, 50, true end
            return false, false, 0, false
        end

        local vp = AP.serverSync.valdris
        local prevIncBank = AP:GetSetting("valdrisIncludeBank")
        local prevIncEq = AP:GetSetting("valdrisIncludeEquipped")
        AP:SetSetting("valdrisIncludeBank", false)
        AP:SetSetting("valdrisIncludeEquipped", false)
        AP.forgeBag = { [0] = { [1] = 0 } } -- intentionally stale tier 0 (server real tier is 1)
        vp.running = true
        vp.skip, vp.skipItem, vp.skipItemAny, vp.readyInfo = {}, {}, {}, {}
        vp.swapAttempts, vp.staleSlotHits, vp.blockedByTier, vp.blockedRules = {}, {}, {}, {}
        vp.inFlightQuery, vp.inFlightDo, vp.pendingRelocate = nil, nil, nil
        vp.nextDoAt = 0
        vp.activeBankReturn = { entry = 50603, sfx = 0, bag = 0, slot = 1, link = bagLink }

        -- 40.10b: While slot (0,1) is temporarily locked, RunValdrisStep must wait ("active_slot_locked"), NOT return item to bank!
        local ok1, st1 = AP:RunValdrisStep()
        assert(st1 == "active_slot_locked" and vp.activeBankReturn ~= nil and not vp.pendingBankReturn,
            "40.10b: Locked active bag slot must wait instead of prematurely returning to ItemBank! got=" .. tostring(st1))

        -- 40.10c: Unlock slot -> sends QUERY -> ASMSG_IPROG_INFO returns cur=1, nxt=2 (stale forgeBag 0 -> 1) -> must immediately send DO (not loop QUERY)!
        slotLocked = false
        _G._TIME = _G._TIME + 1.0
        sentMsgs = {}
        local ok2, st2 = AP:RunValdrisStep()
        assert(ok2 == true and st2 == "query", "40.10c1: Unlocked active item must send ACMSG_IPROG_QUERY! got=" .. tostring(st2))
        sentMsgs = {}
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:1:777888:50603:0:1:2:12:0\t", "WHISPER", UnitName("player"))
        assert(vp.inFlightDo ~= nil and vp.inFlightDo.guid == 777888 and vp.inFlightDo.from == 1 and vp.inFlightDo.to == 2,
            "40.10c2: ASMSG_IPROG_INFO with cur=1 != stale forge=0 must store readyInfo under actualKey and immediately fire ACMSG_IPROG_DO!")

        -- 40.10d: Anti-ping-pong swapAttempts cap blocks 3rd pull of same (eid,sfx) without forging
        vp.inFlightDo = nil
        vp.activeBankReturn = nil
        vp.skip, vp.skipItem, vp.skipItemAny = {}, {}, {}
        vp.swapAttempts = { ["50603:0"] = 2 }
        _G.GetContainerItemLink = function() return nil end
        AP:SetSetting("valdrisIncludeBank", true)
        AP.serverSync.ib.items = { { guid = 9501, entry = 50603, suffix = 0, forge = 0, link = bagLink } }
        AP.serverSync.ib.fullLoaded = true
        local ok3, st3 = AP:RunValdrisStep()
        assert(st3 == "swap_loop" and vp.skipItemAny["50603:0"] == "swap_loop",
            "40.10d: 3rd bank/equip pull of same item without forge must trip swap_loop circuit breaker! got=" .. tostring(st3))

        -- Cleanup
        vp.running = false
        vp.inFlightQuery, vp.inFlightDo, vp.activeBankReturn = nil, nil, nil
        AP:SetSetting("valdrisIncludeBank", prevIncBank)
        AP:SetSetting("valdrisIncludeEquipped", prevIncEq)
        AP.serverSync.ib.items = prevItems
        AP.serverSync.ib.fullLoaded = prevFull
        _G.ItemProgressFrame = oIPF
        _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo = oGNS, oGIL, oGCII
        _G.GetItemInfo, _G.CustomAttuneItemStatus, _G.SendServerMessage = oGII2, oCAS2, oSSM
    end

    -- 40.11: ItemBank login-race & ERR_PROFICIENCY_NEEDED fix (loginGraceUntil, cold tooltip warm, flags+red-line, UI_ERROR_MESSAGE cache)
    do
        local SS = AP.serverSync
        local ibEq = SS.ibEq
        local oGII, oGIL, oGCNS, oGCIL, oGCII = _G.GetItemInfo, _G.GetInventoryItemLink, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo
        local oPCI, oCHI, oECI, oCC = _G.PickupContainerItem, _G.CursorHasItem, _G.EquipCursorItem, _G.ClearCursor
        local oCAIS, oSSM, oSAM, oPIB = _G.CustomAttuneItemStatus, _G.SendServerMessage, _G.SendAddonMessage, _G.PRIME_ItemBank
        local prevAuto, prevBags, prevMask = AP:GetSetting("ibAutoEquip"), AP:GetSetting("ibEquipFromBags"), AP:GetSetting("ibUseAAMask")
        local prevIbItems, prevIbFull, prevWhIbg = SS.ib.items, SS.ib.fullLoaded, SS.wh.ibg

        local tip = SS._ibEnsureScanTip()
        local oTipSH, oTipSB, oTipNL = tip.SetHyperlink, tip.SetBagItem, tip.NumLines
        local oL2, oR2 = _G.AP_IBAutoScanTipTextLeft2, _G.AP_IBAutoScanTipTextRight2
        local tipState = { lines = 0, redRight = false, rightTxt = "" }
        _G.AP_IBAutoScanTipTextLeft2 = {
            GetText = function() return "Персональный предмет" end,
            GetTextColor = function() return 1, 1, 1 end,
            IsShown = function() return true end,
        }
        _G.AP_IBAutoScanTipTextRight2 = {
            GetText = function() return tipState.rightTxt end,
            GetTextColor = function()
                if tipState.redRight then return 1, 0.125, 0.125 end
                return 1, 1, 1
            end,
            IsShown = function() return tipState.rightTxt ~= "" end,
        }
        tip.SetHyperlink = function(self) self._nl4011 = tipState.lines end
        tip.SetBagItem = function(self) self._nl4011 = tipState.lines end
        tip.NumLines = function(self) return self._nl4011 or 0 end

        local sentEq = {}
        _G.SendServerMessage = function(p, b)
            if p == "ACMSG_IB_EQUIP" then sentEq[#sentEq + 1] = tostring(b or "") end
        end
        _G.SendAddonMessage = function(p, b, ch, tgt)
            if p == "ACMSG_IB_EQUIP" then sentEq[#sentEq + 1] = tostring(b or "") end
            if type(oSAM) == "function" then return oSAM(p, b, ch, tgt) end
        end
        _G.CustomAttuneItemStatus = function(eid)
            if eid == 91101 or eid == 91102 or eid == 91103 then return false, false, 0, true end
            return true, false, 100, true
        end
        _G.GetItemInfo = function(id)
            local s = tostring(id or "")
            if id == 91101 or s:find("91101") then return "Тестовое древковое", "item:91101", 4, 245, 80, "Оружие", "Древковое", 1, "INVTYPE_2HWEAPON", "" end
            if id == 91102 or s:find("91102") then return "Тестовый шлем", "item:91102", 4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_HEAD", "" end
            if id == 91103 or s:find("91103") then return "Сумковый топор", "item:91103", 4, 245, 80, "Оружие", "Топор", 1, "INVTYPE_WEAPON", "" end
            return oGII and oGII(id)
        end
        _G.GetInventoryItemLink = function() return nil end
        _G.GetContainerNumSlots = function() return 0 end
        _G.GetContainerItemLink = function() return nil end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        _G.PRIME_ItemBank = nil
        SS.ib.items = { { guid = 911001, entry = 91102, forge = 0, suffix = 0, flags = 49, link = "item:91102:0:0:0:0:0:0:0:80" } }
        SS.ib.fullLoaded = true
        SS.wh.ibg = {}
        AP:SetSetting("ibAutoEquip", true)
        AP:SetSetting("ibEquipFromBags", true)
        AP:SetSetting("ibUseAAMask", false)

        -- 40.11a: PLAYER_ENTERING_WORLD enforces 2.5s loginGraceUntil; early BAG_UPDATE / ASMSG_WH_IBG cannot preempt it
        _G._TIME = (_G._TIME or 100) + 50
        local tLogin = _G._TIME
        tipState.lines, tipState.redRight, tipState.rightTxt = 2, false, "Латы"
        _G._FireEvent("PLAYER_ENTERING_WORLD")
        assert((ibEq.loginGraceUntil or 0) >= tLogin + 2.4, "40.11a1: PLAYER_ENTERING_WORLD must set loginGraceUntil >= now+2.5s!")
        local canNow, whyNow = AP:CanItemBankAutoEquipNow(false)
        assert(canNow == false and whyNow == "login_grace", "40.11a2: CanItemBankAutoEquipNow(false) must return login_grace right after login! got=" .. tostring(whyNow))
        _G._FireEvent("BAG_UPDATE", 0)
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WH_IBG", "911009:91101", "WHISPER", UnitName("player"))
        assert((ibEq.scheduledAt or 0) >= ibEq.loginGraceUntil + 0.05,
            "40.11a3: Early BAG_UPDATE/ASMSG_WH_IBG must NOT preempt loginGraceUntil! sched=" .. tostring(ibEq.scheduledAt) .. " grace=" .. tostring(ibEq.loginGraceUntil))
        local okEarly, rEarly = AP:RunItemBankAutoEquip(false)
        assert(okEarly == false and rEarly == "login_grace" and #sentEq == 0,
            "40.11a4: Automatic RunItemBankAutoEquip during login_grace must NOT equip! got=" .. tostring(rEarly))

        -- 40.11b: Cold tooltip (NumLines < 2) must return 'warm', NEVER optimistically equip!
        _G._TIME = tLogin + 4.0
        SS._ibClearCaches()
        tipState.lines, tipState.redRight, tipState.rightTxt = 0, false, ""
        sentEq = {}
        local okCold, rCold = AP:RunItemBankAutoEquip(false)
        assert(okCold == false and #sentEq == 0,
            "40.11b: Cold unrendered tooltip (NumLines < 2) must NEVER optimistically send ACMSG_IB_EQUIP! got=" .. tostring(rCold) .. " sent=" .. tostring(#sentEq))

        -- 40.11c: Red proficiency line on TextRight2 blocks even when server flags=49 passed!
        _G._TIME = _G._TIME + 5.0
        SS._ibClearCaches()
        SS.ib.items = { { guid = 911002, entry = 91101, forge = 0, suffix = 0, flags = 49, link = "item:91101:0:0:0:0:0:0:0:80" } }
        SS.wh.ibg = {}
        tipState.lines, tipState.redRight, tipState.rightTxt = 2, true, "Древковое"
        sentEq = {}
        local okRed, rRed = AP:RunItemBankAutoEquip(false)
        assert(okRed == false and #sentEq == 0,
            "40.11c: Red TextRight2 proficiency line must block even when flags=49! got=" .. tostring(rRed))

        -- 40.11d: UI_ERROR_MESSAGE 'Вы не знаете, как с этим обращаться.' caches canEquipCache[eid]=false on both IB and Bag, cleared on SKILL_LINES_CHANGED
        _G._TIME = _G._TIME + 5.0
        SS._ibClearCaches()
        ibEq.failUntil = {}
        ibEq.bagFailUntil = {}
        ibEq.inFlightGuid, ibEq.inFlightEntry = nil, nil
        tipState.lines, tipState.redRight, tipState.rightTxt = 2, false, "Топор"
        local bag4011 = { [0] = { [1] = "item:91103:0:0:0:0:0:0:0:80" } }
        local pick4011, bagSwaps4011 = nil, 0
        _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
        _G.GetContainerItemLink = function(b, s) return bag4011[b] and bag4011[b][s] end
        _G.ClearCursor = function() pick4011 = nil end
        _G.PickupContainerItem = function(b, s) pick4011 = bag4011[b] and bag4011[b][s] end
        _G.CursorHasItem = function() return pick4011 ~= nil end
        _G.EquipCursorItem = function() bagSwaps4011 = bagSwaps4011 + 1; pick4011 = nil end
        SS.ib.items = {}
        local okBag1 = AP:RunItemBankAutoEquip(true)
        assert(okBag1 == true and bagSwaps4011 == 1, "40.11d1: First bag equip attempt should fire")
        _G._FireEvent("UI_ERROR_MESSAGE", "Вы не знаете, как с этим обращаться.")
        _G._TIME = _G._TIME + 20.0 -- past old 15s cooldown!
        local okBag2 = AP:RunItemBankAutoEquip(true)
        assert(okBag2 == false and bagSwaps4011 == 1,
            "40.11d2: Proficiency UI_ERROR_MESSAGE must cache canEquipCache[91103]=false (no 15s retry spam!)")
        -- Now test IB inFlight proficiency UI_ERROR_MESSAGE
        SS.ib.items = { { guid = 911002, entry = 91101, forge = 0, suffix = 0, flags = 49, link = "item:91101:0:0:0:0:0:0:0:80" } }
        _G.GetContainerNumSlots = function() return 0 end
        _G.GetContainerItemLink = function() return nil end
        sentEq = {}
        local okIb1 = AP:RunItemBankAutoEquip(true)
        assert(okIb1 == true and #sentEq == 1, "40.11d3: IB equip attempt should fire")
        _G._FireEvent("UI_ERROR_MESSAGE", "Вы не знаете, как с этим обращаться.")
        _G._TIME = _G._TIME + 35.0 -- past old 30s cooldown!
        local okIb2 = AP:RunItemBankAutoEquip(true)
        assert(okIb2 == false and #sentEq == 1,
            "40.11d4: Proficiency UI_ERROR_MESSAGE during IB inFlight must cache canEquipCache[91101]=false!")
        -- Learning weapon skill (SKILL_LINES_CHANGED) must unlock 91101 again!
        _G._FireEvent("SKILL_LINES_CHANGED")
        _G._TIME = _G._TIME + 1.0
        local okIb3 = AP:RunItemBankAutoEquip(true)
        assert(okIb3 == true and #sentEq == 2,
            "40.11d5: SKILL_LINES_CHANGED must clear canEquipCache & failUntil so newly trained weapon equips!")
        ibEq.inFlightGuid, ibEq.inFlightEntry, ibEq.loginGraceUntil = nil, nil, 0

        -- Cleanup 40.11
        tip.SetHyperlink, tip.SetBagItem, tip.NumLines = oTipSH, oTipSB, oTipNL
        _G.AP_IBAutoScanTipTextLeft2, _G.AP_IBAutoScanTipTextRight2 = oL2, oR2
        _G.GetItemInfo, _G.GetInventoryItemLink, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo = oGII, oGIL, oGCNS, oGCIL, oGCII
        _G.PickupContainerItem, _G.CursorHasItem, _G.EquipCursorItem, _G.ClearCursor = oPCI, oCHI, oECI, oCC
        _G.CustomAttuneItemStatus, _G.SendServerMessage, _G.SendAddonMessage, _G.PRIME_ItemBank = oCAIS, oSSM, oSAM, oPIB
        SS.ib.items, SS.ib.fullLoaded, SS.wh.ibg = prevIbItems, prevIbFull, prevWhIbg
        AP:SetSetting("ibAutoEquip", prevAuto)
        AP:SetSetting("ibEquipFromBags", prevBags)
        AP:SetSetting("ibUseAAMask", prevMask)
        SS._ibClearCaches()
    end

    -- 40.12: Valdris cooldown anchor (RESULT arrival, not DO send), high-RTT smooth timer, adaptive THROTTLED backoff, custom valdrisDelaySec & /ap vdelay
    do
        local vp = AP.serverSync.valdris
        local oIPF, oGNS, oGIL, oGCII = _G.ItemProgressFrame, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo
        local oGII2, oCAS2, oSSM = _G.GetItemInfo, _G.CustomAttuneItemStatus, _G.SendServerMessage
        local prevDelay = AP:GetSetting("valdrisDelaySec")
        local prevHello, prevMargin, prevNext, prevDone = vp.hello, vp.throttleMargin, vp.nextDoAt, vp.doneCount
        local prevIncBank, prevIncEq = AP:GetSetting("valdrisIncludeBank"), AP:GetSetting("valdrisIncludeEquipped")

        local fakeIPF = CreateFrame("Frame", "ItemProgressFrame", UIParent)
        fakeIPF:Show()
        _G.ItemProgressFrame = fakeIPF
        AP.serverSync.tryHookValdris()

        local sentMsgs = {}
        _G.SendServerMessage = function(p, b) sentMsgs[#sentMsgs + 1] = { p = p, b = b } end
        local bagLink = "|cffa335ee|Hitem:50603:0:0:0:0:0:0:0:80|h[Тестовая вещь]|h|r"
        local bagItems = { [0] = { [1] = bagLink } }
        _G.GetContainerNumSlots = function(b) return (b == 0) and 16 or 0 end
        _G.GetContainerItemLink = function(b, s) return bagItems[b] and bagItems[b][s] end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        _G.GetItemInfo = function(id)
            if id == 50603 or tostring(id):find("50603") then
                return "Тестовая вещь", bagLink, 4, 264, 80, "Доспехи", "Латы", 1, "INVTYPE_HEAD", ""
            end
            return oGII2 and oGII2(id)
        end
        _G.CustomAttuneItemStatus = function(eid, forge)
            if eid == 50603 then return (tonumber(forge) or 0) <= 0, false, 100, true end
            return false, false, 0, false
        end
        AP:SetSetting("valdrisIncludeBank", false)
        AP:SetSetting("valdrisIncludeEquipped", false)
        AP:SetValdrisDelaySec(0)
        vp.throttleMargin = nil

        -- 40.12a: Server reports 2000ms throttle -> high RTT (0.75s) must STILL anchor nextDoAt = resultAt + 2.15s and show smooth 2.1с/2.2с (never jump straight to 1с!)
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_HELLO", "2:3:2000:120:1:1:1", "WHISPER", UnitName("player"))
        local effA, isCustA, baseA = AP:GetValdrisEffectiveDelay()
        assert(not isCustA and math.abs(baseA - 2.0) < 0.01 and math.abs(effA - 2.15) < 0.01,
            "40.12a1: Auto effective delay on 2000ms server must be 2.15s! got=" .. tostring(effA))
        _G._TIME = (_G._TIME or 200) + 10.0
        local tSend = _G._TIME
        vp.running = true
        vp.doneCount = 0
        vp.cleanStreak = 0
        vp.throttleStreak = 0
        vp.lastDoSentAt = tSend
        vp.inFlightDo = { key = "0:1:" .. bagLink .. ":0", bag = 0, slot = 1, guid = 5511, entry = 50603, sfx = 0, rule = 1, from = 0, to = 1, name = "Тестовая вещь", link = bagLink, at = tSend }
        _G._TIME = tSend + 0.75 -- simulated 750ms RTT + server processing delay
        local tRes = _G._TIME
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:1:50603:0:1:5512\tГотово", "WHISPER", UnitName("player"))
        assert(math.abs((vp.nextDoAt or 0) - (tRes + 2.15)) < 0.02,
            "40.12a2: nextDoAt must anchor to RESULT arrival (+2.15s), NOT tSend! got diff=" .. tostring((vp.nextDoAt or 0) - tRes))
        local goTxt = _G.AP_ValdrisAutoBar and _G.AP_ValdrisAutoBar.goBtn and _G.AP_ValdrisAutoBar.goBtn.label and _G.AP_ValdrisAutoBar.goBtn.label:GetText() or ""
        assert(goTxt:find("2.1", 1, true) or goTxt:find("2.2", 1, true),
            "40.12a3: Running button must show smooth ~2.1s countdown (not jump to 1s)! got=" .. tostring(goTxt))

        -- 40.12b: Manual ASMSG_IPROG_RESULT (inFlightDo == nil) also sets nextDoAt so immediate auto-start waits cleanly
        vp.inFlightDo = nil
        vp.nextDoAt = 0
        _G._TIME = _G._TIME + 5.0
        local tMan = _G._TIME
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:1:50603:1:2:5513\tГотово", "WHISPER", UnitName("player"))
        assert(math.abs((vp.nextDoAt or 0) - (tMan + 2.15)) < 0.02,
            "40.12b: Manual RESULT OK must also set nextDoAt = now + effSec! got diff=" .. tostring((vp.nextDoAt or 0) - tMan))

        -- 40.12c: THROTTLED bumps margin +0.10s beyond old 0.20s cap (to 0.45s after 3x), uses >=0.50s retry backoff, and survives 3 clean forges without shrinking back
        vp.throttleMargin = 0.15
        vp.throttleStreak = 0
        vp.cleanStreak = 0
        for step = 1, 3 do
            _G._TIME = _G._TIME + 3.0
            vp.inFlightDo = { key = "0:1:" .. bagLink .. ":1", bag = 0, slot = 1, guid = 5513, entry = 50603, sfx = 0, rule = 1, from = 1, to = 2, name = "Тестовая вещь", link = bagLink, at = _G._TIME }
            local tThr = _G._TIME
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "2:0:1:50603:1:2:0\tСлишком часто", "WHISPER", UnitName("player"))
            if step == 1 then
                assert((vp.nextDoAt or 0) >= tThr + 0.49, "40.12c1: 1st THROTTLED retry wait must be >=0.50s (not 0.25s)! got=" .. tostring((vp.nextDoAt or 0) - tThr))
            end
        end
        assert((vp.throttleMargin or 0) >= 0.44,
            "40.12c2: 3x THROTTLED must bump throttleMargin past old 0.20s cap to 0.45s! got=" .. tostring(vp.throttleMargin))
        local bumpedM = vp.throttleMargin
        for _ = 1, 3 do
            _G._TIME = _G._TIME + 3.0
            vp.inFlightDo = { key = "0:1:" .. bagLink .. ":1", bag = 0, slot = 1, guid = 5513, entry = 50603, sfx = 0, rule = 1, from = 1, to = 2, name = "Тестовая вещь", link = bagLink, at = _G._TIME }
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:1:50603:1:2:5514\tГотово", "WHISPER", UnitName("player"))
        end
        assert(math.abs((vp.throttleMargin or 0) - bumpedM) < 0.001,
            "40.12c3: 3 clean forges must NOT shrink throttleMargin back down! got=" .. tostring(vp.throttleMargin))

        -- 40.12d: Custom valdrisDelaySec API + /ap vdelay (dot, comma, auto) + clamp [0.5..10.0]
        assert(AP:SetValdrisDelaySec(0.1) == 0.5, "40.12d1: Delay below 0.5 must clamp to 0.5")
        assert(AP:SetValdrisDelaySec(25.0) == 10.0, "40.12d2: Delay above 10.0 must clamp to 10.0")
        SlashCmdList["ATTUNEPARSER"]("vdelay 2,7")
        local effC, isCustC = AP:GetValdrisEffectiveDelay()
        assert(isCustC and math.abs(effC - 2.7) < 0.01, "40.12d3: /ap vdelay 2,7 must set custom 2.7s! got=" .. tostring(effC))
        SlashCmdList["ATTUNEPARSER"]("forge delay 3.4")
        local effC2, isCustC2 = AP:GetValdrisEffectiveDelay()
        assert(isCustC2 and math.abs(effC2 - 3.4) < 0.01, "40.12d3b: /ap forge delay 3.4 must set custom 3.4s! got=" .. tostring(effC2))
        SlashCmdList["ATTUNEPARSER"]("vdelay 2.7")
        _G._TIME = _G._TIME + 5.0
        local tCust = _G._TIME
        vp.inFlightDo = { key = "0:1:" .. bagLink .. ":1", bag = 0, slot = 1, guid = 5514, entry = 50603, sfx = 0, rule = 1, from = 1, to = 2, name = "Тестовая вещь", link = bagLink, at = tCust }
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:1:50603:1:2:5515\tГотово", "WHISPER", UnitName("player"))
        assert(math.abs((vp.nextDoAt or 0) - (tCust + 2.7)) < 0.02,
            "40.12d4: Custom 2.7s delay must set nextDoAt = now + 2.7s! got diff=" .. tostring((vp.nextDoAt or 0) - tCust))
        SlashCmdList["ATTUNEPARSER"]("vdelay auto")
        assert(AP:GetValdrisDelaySec() == 0, "40.12d5: /ap vdelay auto must restore Auto (0)")
        local cyc1 = AP:CycleValdrisDelaySec(1)
        assert(cyc1 > 0, "40.12d6: CycleValdrisDelaySec(1) from Auto must select first preset! got=" .. tostring(cyc1))
        AP:SetValdrisDelaySec(0)

        -- 40.12e: ACMSG_IPROG_QUERY defers >=0.42s after lastDoSentAt (anti-flood protection) and fires cleanly during DO cooldown
        vp.running = true
        vp.inFlightQuery = nil
        vp.inFlightDo = nil
        vp.readyInfo = {}
        vp.skip, vp.skipItem, vp.skipItemAny = {}, {}, {}
        vp.blockedByTier, vp.blockedRules, vp.absorbedMaxSession = {}, {}, {}
        AP.forgeBag[0] = { [1] = 0 }
        _G._TIME = _G._TIME + 5.0
        vp.lastDoSentAt = _G._TIME
        vp.lastResultOkAt = _G._TIME
        vp.nextDoAt = _G._TIME + 2.15
        _G._TIME = _G._TIME + 0.30
        sentMsgs = {}
        local okQw, stQw = AP:RunValdrisStep()
        assert(okQw == false and stQw == "query_wait" and #sentMsgs == 0,
            "40.12e1: Query at 0.30s after lastDoSentAt during cooldown must return query_wait! got=" .. tostring(stQw))
        _G._TIME = _G._TIME + 0.60
        local okQ2, stQ2 = AP:RunValdrisStep()
        assert(okQ2 == true and stQ2 == "query" and #sentMsgs == 1 and sentMsgs[1].p == "ACMSG_IPROG_QUERY",
            "40.12e2: At metronome midpoint (0.90s), ACMSG_IPROG_QUERY must fire cleanly during cooldown! got=" .. tostring(stQ2))

        -- Cleanup 40.12
        vp.running = false
        vp.inFlightQuery, vp.inFlightDo = nil, nil
        vp.whisperHoldAt = nil
        AP._whisperHoldUntil = 0
        vp.hello, vp.throttleMargin, vp.nextDoAt, vp.doneCount = prevHello, prevMargin, prevNext, prevDone
        AP:SetValdrisDelaySec(prevDelay or 0)
        AP:SetSetting("valdrisIncludeBank", prevIncBank)
        AP:SetSetting("valdrisIncludeEquipped", prevIncEq)
        _G.ItemProgressFrame = oIPF
        _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo = oGNS, oGIL, oGCII
        _G.GetItemInfo, _G.CustomAttuneItemStatus, _G.SendServerMessage = oGII2, oCAS2, oSSM
    end

    -- 40.13: AttuneParser_Stats (SlotEnchant, Perks, Guild, Paragon stat19, 4-bucket multiplication, Combat Sim & UI)
    do
        assert(type(AP.CollectHeroStatsBreakdown) == "function" and type(AP.OpenStatsCalc) == "function" and type(AP.ToggleStatsCalc) == "function",
            "40.13a0: AttuneParser_Stats must export CollectHeroStatsBreakdown, OpenStatsCalc, ToggleStatsCalc!")
        local SC = AP.statsCalc
        assert(type(SC) == "table" and type(SC.ParseRussianEffectModifiers) == "function",
            "40.13a1: AP.statsCalc must export parser helpers!")

        -- 40.13a: Russian effect modifier parser (multi-clause, stacks, procs, crit vs crit-dmg)
        local m1 = SC.ParseRussianEffectModifiers("Увеличивает силу на 5% и выносливость на 3%.")
        assert(math.abs(m1.strPct - 5) < 0.01 and math.abs(m1.staPct - 3) < 0.01,
            "40.13a2: Two % in one clause must bind to their own stats! str=" .. tostring(m1.strPct) .. " sta=" .. tostring(m1.staPct))
        local procDesc = "С вероятностью 15% при попадании увеличивает наносимый урон на 4%, суммируется до 5 раз."
        assert(SC.IsProcDescription(procDesc) == true, "40.13a3: Proc description must be detected as proc!")
        local m2 = SC.ParseRussianEffectModifiers(procDesc)
        assert(math.abs(m2.dmgPct - 20) < 0.01,
            "40.13a4: Proc must strip 15% trigger chance and scale 4% x 5 stacks = 20%! got=" .. tostring(m2.dmgPct))
        local m3 = SC.ParseRussianEffectModifiers("Повышает силу на 6%. При критическом ударе повышает скорость атаки на 2%. Суммируется до 5 раз.")
        assert(math.abs(m3.strPct - 6) < 0.01 and math.abs(m3.hastePct - 10) < 0.01,
            "40.13a5: Standalone stack sentence must scale ONLY the preceding clause! str=" .. tostring(m3.strPct) .. " haste=" .. tostring(m3.hastePct))
        local m4 = SC.ParseRussianEffectModifiers("Увеличивает урон от критических ударов на 15%.")
        assert(math.abs(m4.critDmgPct - 15) < 0.01 and m4.critPct == 0,
            "40.13a6: Critical damage must map to critDmgPct, not critPct!")
        local m5 = SC.ParseRussianEffectModifiers("Повышает вероятность нанесения критического удара на 5%.")
        assert(math.abs(m5.critPct - 5) < 0.01 and m5.critDmgPct == 0,
            "40.13a7: Critical strike chance must map to critPct, not critDmgPct!")

        -- Save globals for live collector tests
        local oSE, oSD, oPP, oPSp, oPSC, oPSB, oSF = _G.Custom_SlotEnchant, _G.serverData, _G.PearkProgress, _G.PearkSpells, _G.PearkSubcategoryActiveCounts, _G.PearkSubcategoryBonuses, _G.PRIME_SetForge
        local oUS, oUAP, oUA, oUHM, oUC, oUB, oIG, oGL, oGXP, oGNP, oGP, oGSI, oGIIL, oGE = _G.UnitStat, _G.UnitAttackPower, _G.UnitArmor, _G.UnitHealthMax, _G.UnitClass, _G.UnitBuff, _G.IsInGuild, _G.GetGuildLevel, _G.GetGuildXP, _G.GetGuildNumPerks, _G.GetGuildPerks, _G.GetSpellInfo, _G.GetInventoryItemLink, _G.GetExpertise

        -- 40.13b + 40.13c: Mock SlotEnchant (including empty Neck slot!), Paragon (flat stat19=50), Perks & Guild
        _G.Custom_SlotEnchant = {
            SUM_ORDER = { "S1", "S7", "H2", "H4", "RUN" },
            SUM_LABEL = { S1 = "Сила", S7 = "Сила атаки", H2 = "Крит. урон", H4 = "Вампиризм", RUN = "Скорость бега" },
            SLOT_NAME = { [1] = "Шея", [6] = "Ноги" },
            MyMap = { [1] = 1401, [6] = 1406 },
            MyLevel = { [1] = 1, [6] = 5 },
            Info = {
                [1401] = { id = 1401, name = "Натиск", icon = "Interface\\Icons\\INV_Jewelry_Necklace_01", desc = "АП +2%" },
                [1406] = { id = 1406, name = "Накладки из ледяной чешуи", icon = "Interface\\Icons\\INV_Misc_ArmorKit_31", desc = "Сила +3.44%" },
            },
            EffectsLine = function(inf, lvl) return (inf and inf.desc or "") .. " (ур." .. tostring(lvl) .. ")" end,
            SummaryTotals = function() return { S1 = 3.44, S7 = 13.92, H2 = 24.96, H4 = 2.24, RUN = 13 } end,
        }
        _G.serverData = {
            level = 455, lvlBonus = 1000, lvlPct = 250, lvlStep = 100, lvlNext = 500, lvlMaxLvl = 1000, lvlBonusMax = 2500,
            resBonus = 1000, resSchools = 5, stat19 = 50, stat21 = 105, dlvl = 0, dlvlBonus = 0, mapXP = 100, availablePoints = 0,
        }
        -- Verify Paragon XP Breakdown picks up flat serverData.stat19 = 50 -> +25%
        local pxFix = AP:GetParagonXPBreakdown()
        assert(pxFix.paragonPerkPts == 50 and math.abs((pxFix.paragonPerkPct or 0) - 25.0) < 0.01,
            "40.13b0: GetParagonXPBreakdown must read flat serverData.stat19 (50 -> +25%)! got pts=" .. tostring(pxFix.paragonPerkPts))

        -- Mock tooltip scanner via spell IDs for perks & guild perks
        local mockSpells = {
            [700101] = { "Стальная воля", "Увеличивает силу на 8%." },
            [700102] = { "Ярость берсерка", "При попадании увеличивает силу на 12% в течение 10 сек." },
            [700596] = { "Мастерство подкатегории", "Увеличивает наносимый урон на 5%." },
            [940020] = { "Гильдейский бонус: Могущество", "Увеличивает все характеристики на 5%." },
            [940016] = { "Гильдейский бонус: Кровь и отвага Уровень 5", "Увеличивает наносимый урон на 10%." },
        }
        _G.GetSpellInfo = function(sid)
            local rec = mockSpells[tonumber(sid)]
            if rec then return rec[1] end
            return oGSI and oGSI(sid) or nil
        end
        _G.PearkProgress = {
            [11] = { active = true, currentRank = 3, maxRank = 5 },
            [12] = { active = true, currentRank = 1, maxRank = 5 },
            [13] = { active = false, currentRank = 5, maxRank = 5 },
        }
        _G.PearkSpells = {
            { setID = 11, rank = 3, spellID = 700101 },
            { setID = 12, rank = 1, spellID = 700102 },
        }
        _G.PearkSubcategoryActiveCounts = { [10] = 2 }
        -- Live server format: flat array of { subcategoryID, requiredActiveCount, spellID, spellMode }
        _G.PearkSubcategoryBonuses = { { subcategoryID = 10, requiredActiveCount = 1, spellID = 700596, spellMode = 0 } }
        _G.PRIME_SetForge = { activeTree = 2, branches = { [2] = { v2 = 4, v4 = 7 } } }
        _G.IsInGuild = function() return true end
        _G.GetGuildLevel = nil
        _G.GetGuildXP = function() return 25, 1000, 5000 end
        _G.GetGuildNumPerks = function() return 2 end
        _G.GetGuildPerks = function(i)
            if i == 1 then return 940020, 15 end
            if i == 2 then return 940016, 25 end
        end
        _G.GetExpertise = function() return 26, 26 end
        _G.UnitClass = function() return "Паладин", "PALADIN" end
        _G.UnitStat = function(_, idx)
            if idx == 1 then return 90260, 90260, 89954, 0 end
            if idx == 3 then return 100000, 100000, 99700, 0 end
            return 10000, 10000, 9800, 0
        end
        _G.UnitAttackPower = function() return 235597, 40369, 0 end
        _G.UnitArmor = function() return 20000, 20000 end
        _G.UnitHealthMax = function() return 1461179 end
        _G.GetInventoryItemLink = function(_, invId)
            if invId == 2 then return nil end -- Neck empty, yet slot enchant 1401 must still be shown!
            if invId == 7 then return "|cffa335ee|Hitem:50694:0:0:0:0:0:0:0:80|h[Ножные латы теста]|h|r" end
            return nil
        end

        -- Hook AP_StatsCalcScanTip SetHyperlink for deterministic spell descriptions
        local origCreateFrame = _G.CreateFrame
        local function WireTipMock(tip)
            if not tip or tip._ap4013Wired then return end
            tip._ap4013Wired = true
            local lines = {}
            tip.ClearLines = function() lines = {} end
            tip.NumLines = function() return #lines end
            tip.SetHyperlink = function(_, link)
                lines = {}
                local sid = tonumber(tostring(link or ""):match("spell:(%d+)"))
                local rec = sid and mockSpells[sid]
                if rec then
                    lines[1] = rec[1]
                    lines[2] = rec[2]
                end
                for i = 1, 4 do
                    local fn = "AP_StatsCalcScanTipTextLeft" .. i
                    _G[fn] = _G[fn] or {}
                    local txt = lines[i]
                    _G[fn].GetText = function() return txt end
                end
            end
        end
        _G.CreateFrame = function(ft, name, par, tmpl)
            local f = origCreateFrame(ft, name, par, tmpl)
            if name == "AP_StatsCalcScanTip" then WireTipMock(f) end
            return f
        end
        if _G.AP_StatsCalcScanTip then WireTipMock(_G.AP_StatsCalcScanTip) end

        -- Case 1: No active buffs, Legend diff (3) + Kings + Procs
        _G.UnitBuff = function() return nil end
        local d1 = AP:CollectHeroStatsBreakdown({ diff = 3, kings = true, motw = false, mightInt = false, procs = true })
        _G.CreateFrame = origCreateFrame

        assert(d1.slotEnchants.available and d1.slotEnchants.enchantedCount == 2 and d1.slotEnchants.maxedCount == 1 and d1.slotEnchants.upgradableCount == 1,
            "40.13b1: SlotEnchant counts must be 2 enchanted, 1 maxed, 1 upgradable!")
        local foundEmptyNeck = false
        for _, sl in ipairs(d1.slotEnchants.slots) do
            if sl.slot0 == 1 and sl.enchName == "Натиск" and sl.eqName == nil then foundEmptyNeck = true end
        end
        assert(foundEmptyNeck, "40.13b2: Empty Neck slot must still report active slot enchant 'Натиск'!")

        assert(d1.live.exp == 26 and d1.guild.guildLevel == 25,
            "40.13c0: Multi-return GetExpertise(26,26) and GetGuildXP(25,...) must parse cleanly! exp=" .. tostring(d1.live.exp) .. " gLvl=" .. tostring(d1.guild.guildLevel))
        -- 4 independent buckets for Strength: Slot (+3.44%) * Perk (+8%) * Guild (+5%) * Paragon (+10%)
        local expKnownStr = 1.0344 * 1.08 * 1.05 * 1.10
        assert(math.abs(d1.primary.str.mKnown - expKnownStr) < 0.0005,
            string.format("40.13c1: Strength 4-bucket multiplier mismatch! exp=%.5f got=%.5f", expKnownStr, d1.primary.str.mKnown))
        assert(math.abs(d1.primary.str.prPct - 12.0) < 0.01,
            "40.13c2: Proc perk (+12% Str) must be tracked separately in prPct! got=" .. tostring(d1.primary.str.prPct))
        assert(d1.sim.addKings == true and d1.primary.str.sim > d1.primary.str.live,
            "40.13d1: Kings + Procs must project higher Strength in combat!")
        -- Legend diff (3): dmg -60% (x0.40), armor -45% (x0.55) after Kings +10% Agi (+1000*2 = +2000 armor -> 22000 * 0.55 = 12100)
        local expDmg = 1.05 * 1.10 * 0.40
        assert(math.abs(d1.sim.dmgMultTotal - expDmg) < 0.001,
            string.format("40.13d2: Legend dmg multiplier mismatch! exp=%.4f got=%.4f", expDmg, d1.sim.dmgMultTotal))
        assert(d1.sim.armor == 12100, "40.13d3: Legend -45% armor on (20000 + 2000 Kings Agi) must be 12100! got=" .. tostring(d1.sim.armor))
        local d1NoBuff = AP:CollectHeroStatsBreakdown({ diff = 3, kings = false, motw = false, mightInt = false, procs = false })
        assert(d1NoBuff.sim.armor == 11000, "40.13d3b: Legend -45% armor without Kings must be 11000! got=" .. tostring(d1NoBuff.sim.armor))
        assert(math.abs(d1.sim.critDmgMult - (2.0 * 1.2496 * 1.21)) < 0.001,
            "40.13d4: Crit damage multiplier must apply +24.96% slot enchant * +21% Paragon stat21! got=" .. tostring(d1.sim.critDmgMult))

        -- Case 2: Kings ALREADY active via UnitBuff -> must NOT double-count!
        _G.UnitBuff = function(_, idx)
            if idx == 1 then return "Благословение королей", nil, nil, 0, nil, nil, nil, nil, nil, nil, 20217 end
            return nil
        end
        local d2 = AP:CollectHeroStatsBreakdown({ diff = 0, kings = true, procs = false })
        assert(d2.buffs.hasKings == true and d2.sim.addKings == false and d2.primary.str.sim == d2.primary.str.live,
            "40.13d5: Active Kings buff must not be double-counted when kings=true!")

        -- 40.13e: UI smoke test (c4 button, AP_StatsCalcFrame, tabs, filters, sim buttons, /ap stats toggle)
        AP:OpenUI("summary")
        local sumTab = AttuneParserFrame and AttuneParserFrame.tabPanels and AttuneParserFrame.tabPanels.summary
        assert(sumTab and sumTab._c4 and sumTab._c4._statsCalcBtn, "40.13e1: Summary c4 card must have _statsCalcBtn!")
        sumTab._c4._statsCalcBtn._scripts.OnClick(sumTab._c4._statsCalcBtn)
        local scf = _G.AP_StatsCalcFrame
        assert(scf and scf:IsShown(), "40.13e2: Clicking c4 Расчёт button must open AP_StatsCalcFrame!")
        scf.tabSlotBtn._scripts.OnClick(scf.tabSlotBtn)
        assert(scf.pSlots:IsShown() and not scf.pSummary:IsShown(), "40.13e3: Switching to Slot Enchants tab must show pSlots!")
        scf.tabPerkBtn._scripts.OnClick(scf.tabPerkBtn)
        assert(scf.pPerks:IsShown() and #(scf.perkData or {}) >= 4, "40.13e4: Switching to Perks tab must populate perkData!")
        for _, fb in ipairs(scf.perkFilterBtns) do fb._scripts.OnClick(fb) end
        scf.tabSumBtn._scripts.OnClick(scf.tabSumBtn)
        scf.diffBtns[4]._scripts.OnClick(scf.diffBtns[4])
        scf.chkKings._scripts.OnClick(scf.chkKings)
        scf.chkProcs._scripts.OnClick(scf.chkProcs)
        assert(scf.pSummary:IsShown(), "40.13e5: Summary tab controls must refresh cleanly without error!")
        SlashCmdList["ATTUNEPARSER"]("stats")
        assert(not scf:IsShown(), "40.13e6: /ap stats while open on summary tab must toggle AP_StatsCalcFrame closed!")
        SlashCmdList["ATTUNEPARSER"]("stats slots")
        assert(scf:IsShown() and scf.pSlots:IsShown(), "40.13e7: /ap stats slots must open directly to Slot Enchants tab!")
        scf:Hide()

        -- Restore all mocked globals
        _G.Custom_SlotEnchant, _G.serverData, _G.PearkProgress, _G.PearkSpells, _G.PearkSubcategoryActiveCounts, _G.PearkSubcategoryBonuses, _G.PRIME_SetForge = oSE, oSD, oPP, oPSp, oPSC, oPSB, oSF
        _G.UnitStat, _G.UnitAttackPower, _G.UnitArmor, _G.UnitHealthMax, _G.UnitClass, _G.UnitBuff, _G.IsInGuild, _G.GetGuildLevel, _G.GetGuildXP, _G.GetGuildNumPerks, _G.GetGuildPerks, _G.GetSpellInfo, _G.GetInventoryItemLink, _G.GetExpertise = oUS, oUAP, oUA, oUHM, oUC, oUB, oIG, oGL, oGXP, oGNP, oGP, oGSI, oGIIL, oGE

        -- 40.13f: Meta-gem ("Стремительный алмаз небесного сияния"), Set Conversion ("Мудрость Белого целителя" 10% Int->SP),
        --         Socket bonus, Trinket proc & On-Use, Talents (Следующий ранг truncation + single-spell guard + talent proc)
        do
            -- Parser unit checks (decimals, conversions, flat stats, meta run speed)
            local md, _, _ = SC.ParseRussianEffectModifiers("Увеличивает силу на 3,44% и крит. урон на 24.96%.")
            assert(math.abs(md.strPct - 3.44) < 0.005 and math.abs(md.critDmgPct - 24.96) < 0.005,
                string.format("40.13f1: Decimal percentages must be preserved! str=%.3f critDmg=%.3f", md.strPct, md.critDmgPct))
            local mc, _, ccv = SC.ParseRussianEffectModifiers("Увеличивает силу заклинаний на 10% от интеллекта.")
            assert(mc.spPct == 0 and mc.intPct == 0 and #ccv == 1 and ccv[1].src == "int" and ccv[1].dst == "sp" and math.abs(ccv[1].pct - 10) < 0.01,
                "40.13f2: '10% от интеллекта' must parse ONLY as int->sp conversion, not direct spPct/intPct!")
            local mgM = SC.ParseRussianEffectModifiers("+42 к силе атаки и небольшое увеличение скорости бега")
            local mgF = SC.ParseRussianFlatStats("+42 к силе атаки и небольшое увеличение скорости бега")
            assert(mgM.runPct == 0 and mgF.ap == 42,
                "40.13f3: Swift Skyflare Diamond must parse +42 AP and NOT add fake server run speed! ap=" .. tostring(mgF.ap) .. " run=" .. tostring(mgM.runPct))

            local oGIIL2, oGIG, oGNTT, oGNT, oGTI, oGATG = _G.GetInventoryItemLink, _G.GetItemGem, _G.GetNumTalentTabs, _G.GetNumTalents, _G.GetTalentInfo, _G.GetActiveTalentGroup
            local oUS2, oUAP2, oUB2, oUC2, oGSD2, oSE2 = _G.UnitStat, _G.UnitAttackPower, _G.UnitBuff, _G.UnitClass, _G.GetSpellBonusDamage, _G.Custom_SlotEnchant
            _G.Custom_SlotEnchant = nil
            _G.UnitClass = function() return "Жрец", "PRIEST" end
            _G.UnitBuff = function() return nil end
            _G.UnitStat = function(_, idx)
                if idx == 4 then return 10000, 10000, 9800, 0 end -- 10000 Intellect
                return 2000, 2000, 1800, 0
            end
            _G.UnitAttackPower = function() return 5000, 0, 0 end
            _G.GetSpellBonusDamage = function() return 4000 end
            _G.GetInventoryItemLink = function(_, sl)
                if sl == 1 then return "|cffa335ee|Hitem:24264:0:0:0:0:0:0:0:80|h[Капюшон Белого целителя]|h|r" end
                if sl == 7 then return "|cffa335ee|Hitem:24261:0:0:0:0:0:0:0:80|h[Штаны Белого целителя]|h|r" end
                if sl == 13 then return "|cffa335ee|Hitem:47464:0:0:0:0:0:0:0:80|h[Выбор смерти]|h|r" end
                return nil
            end
            _G.GetItemGem = function(lk, g)
                if lk and lk:find("24264", 1, true) and g == 1 then
                    return "Стремительный алмаз небесного сияния", "|cff0070dd|Hitem:41339:0:0:0:0:0:0:0:80|h[Стремительный алмаз небесного сияния]|h|r"
                end
                return nil
            end
            _G.GetActiveTalentGroup = function() return 1 end
            _G.GetNumTalentTabs = function() return 1 end
            _G.GetNumTalents = function() return 3 end
            _G.GetTalentInfo = function(_, idx)
                if idx == 1 then return "Божественная сила", "", 1, 1, 2, 3 end
                if idx == 2 then return "Улучшенный Экзорцизм", "", 2, 1, 3, 3 end
                if idx == 3 then return "Отмщение", "", 3, 1, 3, 3 end
            end

            local metaIsGrey = false
            local tip = _G.AP_StatsCalcScanTip
            local curLines = {}
            local function SetTipRows(rows)
                curLines = rows
                for i = 1, 16 do
                    local fn = "AP_StatsCalcScanTipTextLeft" .. i
                    _G[fn] = _G[fn] or {}
                    local row = rows[i]
                    _G[fn].GetText = function() return row and row[1] or nil end
                    _G[fn].GetTextColor = function()
                        if not row then return 1, 1, 1 end
                        return row[2] or 1, row[3] or 1, row[4] or 1
                    end
                end
            end
            local prevNumL, prevSetInv, prevSetHyp, prevSetTal = tip.NumLines, tip.SetInventoryItem, tip.SetHyperlink, tip.SetTalent
            tip.NumLines = function() return #curLines end
            tip.SetInventoryItem = function(_, _, sl)
                if sl == 1 then
                    local mr = metaIsGrey and 0.5 or 1.0
                    SetTipRows({
                        { "Капюшон Белого целителя", 0.64, 0.21, 0.93 },
                        { "Требуется хотя бы 2 камня желтого цвета", mr, mr, mr },
                        { "При соответствии цвета: +8 к силе", 0.0, 1.0, 0.0 },
                        { "Мудрость Белого целителя (2/2)", 1.0, 0.82, 0.0 },
                        { "Комплект (2 предмета): Увеличивает силу заклинаний на 10% от интеллекта.", 0.0, 1.0, 0.0 },
                    })
                elseif sl == 7 then
                    SetTipRows({
                        { "Штаны Белого целителя", 0.64, 0.21, 0.93 },
                        { "Мудрость Белого целителя (2/2)", 1.0, 0.82, 0.0 },
                        { "Комплект (2 предмета): Увеличивает силу заклинаний на 10% от интеллекта.", 0.0, 1.0, 0.0 },
                    })
                elseif sl == 13 then
                    SetTipRows({
                        { "Выбор смерти", 0.64, 0.21, 0.93 },
                        { "Если на персонаже: При нанесении урона с вероятностью 30% повышает силу на 450 на 15 сек.", 0.0, 1.0, 0.0 },
                        { "Использование: Повышает силу атаки на 1000 на 20 сек.", 0.0, 1.0, 0.0 },
                    })
                else
                    SetTipRows({})
                end
            end
            tip.SetHyperlink = function(_, link)
                if tostring(link or ""):find("41339", 1, true) then
                    SetTipRows({
                        { "Стремительный алмаз небесного сияния", 0.0, 0.44, 0.87 },
                        { "+42 к силе атаки и небольшое увеличение скорости бега", 1, 1, 1 },
                        { "Требуется хотя бы 2 камня желтого цвета", 1, 1, 1 },
                        { "\"Подходит только в гнездо для особого самоцвета.\"", 1, 0.82, 0 },
                    })
                else
                    SetTipRows({})
                end
            end
            tip.SetTalent = function(_, _, idx)
                if idx == 1 then
                    SetTipRows({
                        { "Божественная сила", 1, 1, 1 },
                        { "Ранг 2/3", 1, 1, 1 },
                        { "Увеличивает силу на 10%.", 1, 0.82, 0 },
                        { "Следующий ранг:", 1, 1, 1 },
                        { "Увеличивает силу на 15%.", 1, 0.82, 0 },
                    })
                elseif idx == 2 then
                    SetTipRows({
                        { "Улучшенный Экзорцизм", 1, 1, 1 },
                        { "Увеличивает урон от способности «Экзорцизм» на 15%.", 1, 0.82, 0 },
                    })
                elseif idx == 3 then
                    SetTipRows({
                        { "Отмщение", 1, 1, 1 },
                        { "При критическом ударе увеличивает наносимый урон на 3%, суммируется до 3 раз.", 1, 0.82, 0 },
                    })
                else
                    SetTipRows({})
                end
            end

            -- Active Meta + Set (deduped across 2 slots) + Talents + Trinket proc/use
            local dF = AP:CollectHeroStatsBreakdown({ diff = 0, kings = true, procs = true })
            assert(dF.gear.metaGem and dF.gear.metaGem.active == true and dF.gear.metaGem.metaRunNotApplied == true and dF.gear.gemFlat.ap == 42 and dF.gear.gemFlat.str == 8 and dF.sim.runTotal == 0,
                "40.13f4: Active meta-gem (+42 AP, run not applied by server) and socket bonus (+8 Str) must be counted accurately! ap=" .. tostring(dF.gear.gemFlat.ap) .. " str=" .. tostring(dF.gear.gemFlat.str) .. " run=" .. tostring(dF.sim.runTotal))
            assert(#dF.gear.sets == 1 and #dF.conversions == 1 and dF.conversions[1].curVal == 1000,
                "40.13f5: Set bonus on 2 slots must deduplicate to 1 conversion (10% of 10000 Int = +1000 SP)! sets=" .. tostring(#dF.gear.sets) .. " cv=" .. tostring(dF.conversions[1] and dF.conversions[1].curVal))
            -- Kings (+10% Int = +1000 Int) -> White Remedy 10% Int->SP conversion adds +100 SP to 4000 SP => 4100 SP!
            assert(dF.sim.sp == 4100, "40.13f6: White Remedy 10% Int->SP must project +100 SP from +1000 Kings Int! got=" .. tostring(dF.sim.sp))
            -- Talent 1 must read ONLY 10% Str (NOT +15% from Следующий ранг); Talent 2 single-spell must NOT add 15% global dmg; Talent 3 proc = +9% dmg!
            assert(math.abs(dF.talents.passiveMods.strPct - 10) < 0.01 and dF.talents.passiveMods.dmgPct == 0 and math.abs(dF.talents.procMods.dmgPct - 9) < 0.01,
                string.format("40.13f7: Talents mismatch! str=%.1f dmg=%.1f procDmg=%.1f", dF.talents.passiveMods.strPct, dF.talents.passiveMods.dmgPct, dF.talents.procMods.dmgPct))
            assert(#dF.gear.procs == 2 and dF.gear.procFlat.str == 450 and dF.gear.procFlat.ap == 1000,
                "40.13f8: Trinket proc (+450 Str) and On-Use (+1000 AP) must both be detected!")
            assert(math.abs(dF.sim.dmgMultTotal - 1.09) < 0.005,
                "40.13f9: Talent proc (+9% dmg) must apply to sim.dmgMultTotal when procs=true! got=" .. tostring(dF.sim.dmgMultTotal))

            -- Inactive Meta-Gem (grey requirement line) must NOT add +42 AP or +8% run speed!
            metaIsGrey = true
            _G._FireEvent("SOCKET_INFO_SUCCESS")
            local dInactive = AP:CollectHeroStatsBreakdown({ diff = 0, kings = false, procs = false })
            assert(dInactive.gear.metaGem and dInactive.gear.metaGem.active == false and dInactive.gear.gemFlat.ap == 0 and dInactive.sim.runTotal == 0,
                "40.13f10: Inactive meta-gem (grey req line) must NOT add AP or run speed!")

            -- Restore 40.13f mocks
            tip.NumLines, tip.SetInventoryItem, tip.SetHyperlink, tip.SetTalent = prevNumL, prevSetInv, prevSetHyp, prevSetTal
            _G.GetInventoryItemLink, _G.GetItemGem, _G.GetNumTalentTabs, _G.GetNumTalents, _G.GetTalentInfo, _G.GetActiveTalentGroup = oGIIL2, oGIG, oGNTT, oGNT, oGTI, oGATG
            _G.UnitStat, _G.UnitAttackPower, _G.UnitBuff, _G.UnitClass, _G.GetSpellBonusDamage, _G.Custom_SlotEnchant = oUS2, oUAP2, oUB2, oUC2, oGSD2, oSE2
            _G._FireEvent("PLAYER_EQUIPMENT_CHANGED")
            _G._FireEvent("PLAYER_TALENT_UPDATE")
        end

        -- 40.13g: Paragon Red.8 full stats integration (level +10% stats/SP/heal, stat21 Crit Damage +21%, stat1..5 flat, stat22..26 +10% avoid, pending exclusion)
        do
            local oSDg, oPSTg, oSEg, oPKg = _G.serverData, _G.ParagonStats, _G.Custom_SlotEnchant, _G.PearkProgress
            _G.Custom_SlotEnchant = nil
            _G.PearkProgress = nil
            _G.ParagonStats = nil
            _G.serverData = {
                level = 455,
                lvlBonus = 1000,
                lvlStep = 100,
                lvlPct = 250,
                lvlNext = 500,
                lvlBonusMax = 2500,
                resBonus = 1000,
                resSchools = 5,
                availablePoints = 0,
                stat1 = 10, -- +100 flat Str
                stat5 = 5,  -- +50 flat SP
                stat19 = 50, -- +25% Paragon XP
                stat20 = 50, -- +50 silver gold drop
                stat21 = 110, -- 105 committed + 5 pending = +21% Crit Damage!
                stat21Pending = 5,
                stat22 = 50, stat23 = 50, stat24 = 50, stat25 = 50, stat26 = 50,
            }
            local dPg = AP:CollectHeroStatsBreakdown({ diff = 0 })
            assert(math.abs((dPg.paragon.lvlBonusPct or 0) - 10.0) < 0.01,
                "40.13g1: Paragon level 455 lvlBonus must be +10%! got=" .. tostring(dPg.paragon.lvlBonusPct))
            assert(math.abs((dPg.paragon.mods.critDmgPct or 0) - 21.0) < 0.01 and math.abs((dPg.sim.critDmgPara or 0) - 21.0) < 0.01,
                "40.13g2: Paragon stat21 (105 committed, 5 pending) must yield +21% crit damage! got=" .. tostring(dPg.paragon.mods.critDmgPct))
            assert(math.abs(dPg.sim.critDmgMult - (2.0 * 1.21)) < 0.005,
                "40.13g3: sim.critDmgMult must include Paragon +21% crit damage (2.0 * 1.21 = 2.42)! got=" .. tostring(dPg.sim.critDmgMult))
            assert(math.abs(dPg.sim.healMultTotal - 1.10) < 0.005 and math.abs((dPg.sim.paraSpPct or 0) - 10.0) < 0.01,
                "40.13g4: Paragon level bonus (+10%) must apply to healMultTotal and paraSpPct! heal=" .. tostring(dPg.sim.healMultTotal))
            assert(dPg.paragon.flat.str == 100 and dPg.primary.str.paraFlat == 100 and dPg.paragon.flat.sp == 50,
                "40.13g5: Paragon flat stat1(10)=+100 Str and stat5(5)=+50 SP must enter para.flat & CalcChain! str=" .. tostring(dPg.primary.str.paraFlat))
            assert(math.abs((dPg.sim.paraAvoidPct or 0) - 10.0) < 0.01 and dPg.paragon.resSchools == 5 and dPg.paragon.resists[22] == 250,
                "40.13g6: Paragon resistance bonus (+10% avoid, 5 schools, +250 Arcane res) must be detected!")
            assert(math.abs((dPg.paragon.xpBonusPct or 0) - 25.0) < 0.01 and math.abs((dPg.paragon.goldBonusSilver or 0) - 50.0) < 0.01,
                "40.13g7: Paragon XP (+25%) and Gold (+50 silver) must be parsed accurately!")
            -- Verify UI refresh renders cleanly with Paragon Red.8 stats & Tab 3 entries
            AP:OpenStatsCalc("summary")
            AP:OpenStatsCalc("perks")
            _G.AP_StatsCalcFrame:Hide()
            _G.serverData, _G.ParagonStats, _G.Custom_SlotEnchant, _G.PearkProgress = oSDg, oPSTg, oSEg, oPKg
        end

        -- 40.13h: Custom_SlotSockets (ASMSG_SSOCK_MAP + ASMSG_SSOCK_META) capture, meta activation, CalcChain & critDmgMult integration
        do
            local oSDh, oSEh, oPKh, oGIIh, oGILh, oGIGh = _G.serverData, _G.Custom_SlotEnchant, _G.PearkProgress, _G.GetItemInfo, _G.GetInventoryItemLink, _G.GetItemGem
            _G.serverData = { level = 0, lvlBonus = 0 }
            _G.Custom_SlotEnchant = nil
            _G.PearkProgress = nil
            _G.GetInventoryItemLink = function() return nil end
            _G.GetItemGem = function() return nil end

            local ssGemsInfo = {
                [41285] = { "Хаотический алмаз небесного сияния", "|cff0070dd|Hitem:41285:0:0:0:0:0:0:0:80|h[Хаотический алмаз небесного сияния]|h|r" },
                [41339] = { "Стремительный алмаз небесного сияния", "|cff0070dd|Hitem:41339:0:0:0:0:0:0:0:80|h[Стремительный алмаз небесного сияния]|h|r" },
                [40111] = { "Рельефный багровый рубин", "|cff0070dd|Hitem:40111:0:0:0:0:0:0:0:80|h[Рельефный багровый рубин]|h|r" },
                [40113] = { "Рунический багровый рубин", "|cff0070dd|Hitem:40113:0:0:0:0:0:0:0:80|h[Рунический багровый рубин]|h|r" },
            }
            _G.GetItemInfo = function(q)
                local id = tonumber(q) or AP.ExtractItemId(q)
                local m = id and ssGemsInfo[id]
                if m then return m[1], m[2], 3, 80, 0, "Самоцветы", "Красный" end
                return oGIIh and oGIIh(q) or nil
            end

            local tip = _G.AP_StatsCalcScanTip
            local curLines = {}
            local function SetSSRows(rows)
                curLines = rows
                for i = 1, 12 do
                    local fn = "AP_StatsCalcScanTipTextLeft" .. i
                    _G[fn] = _G[fn] or {}
                    local row = rows[i]
                    _G[fn].GetText = function() return row and row[1] or nil end
                    _G[fn].GetTextColor = function()
                        if not row then return 1, 1, 1 end
                        return row[2] or 1, row[3] or 1, row[4] or 1
                    end
                end
            end
            local prevNumL, prevSetInv, prevSetHyp = tip.NumLines, tip.SetInventoryItem, tip.SetHyperlink
            tip.NumLines = function() return #curLines end
            tip.SetHyperlink = function(_, link)
                local s = tostring(link or "")
                if s:find("41285", 1, true) then
                    SetSSRows({
                        { "Хаотический алмаз небесного сияния", 0.0, 0.44, 0.87 },
                        { "+21 к рейтингу критического удара и +3% к критическому урону", 1, 1, 1 },
                        { "Требуется хотя бы 2 синих камня", 1, 1, 1 },
                        { "\"Подходит только в гнездо для особого самоцвета.\"", 1, 0.82, 0 },
                    })
                elseif s:find("41339", 1, true) then
                    SetSSRows({
                        { "Стремительный алмаз небесного сияния", 0.0, 0.44, 0.87 },
                        { "+42 к силе атаки и небольшое увеличение скорости бега", 1, 1, 1 },
                        { "Требуется хотя бы 2 желтых камня", 1, 1, 1 },
                        { "\"Подходит только в гнездо для особого самоцвета.\"", 1, 0.82, 0 },
                    })
                elseif s:find("40111", 1, true) then
                    SetSSRows({
                        { "Рельефный багровый рубин", 0.0, 0.44, 0.87 },
                        { "+20 к силе", 1, 1, 1 },
                    })
                elseif s:find("40113", 1, true) then
                    SetSSRows({
                        { "Рунический багровый рубин", 0.0, 0.44, 0.87 },
                        { "+23 к силе заклинаний", 1, 1, 1 },
                    })
                else
                    SetSSRows({})
                end
            end

            -- 1. Active head meta + Chest +20 Str + Trinket1 +23 SP via CHAT_MSG_ADDON
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_SSOCK_MAP", "0:0:41285;4:0:40111;12:0:40113", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_SSOCK_META", "2:1:2:1", "WHISPER", UnitName("player"))
            -- Spoofed message from another player must be ignored
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_SSOCK_MAP", "", "WHISPER", "EvilSpoofer")

            local dSS1 = AP:CollectHeroStatsBreakdown({ diff = 0 })
            assert(dSS1.slotSockets and dSS1.slotSockets.loaded == true and dSS1.slotSockets.gemCount == 3,
                "40.13h1: SlotSockets must capture 3 gems and ignore spoofed whisper! cnt=" .. tostring(dSS1.slotSockets and dSS1.slotSockets.gemCount))
            assert(dSS1.slotSockets.metaGem and dSS1.slotSockets.metaGem.active == true and dSS1.slotSockets.metaState.b == 2,
                "40.13h2: Head slot meta gem must be active when ASMSG_SSOCK_META met=1!")
            assert(dSS1.slotSockets.flat.str == 20 and dSS1.slotSockets.flat.sp == 23 and dSS1.slotSockets.flat.crit == 21,
                "40.13h3: SlotSockets flat stats must sum +20 Str, +23 SP, +21 Crit! str=" .. tostring(dSS1.slotSockets.flat.str) .. " sp=" .. tostring(dSS1.slotSockets.flat.sp))
            assert(dSS1.primary.str.slotGemFlat == 20 and math.abs((dSS1.slotSockets.mods.critDmgPct or 0) - 3.0) < 0.01,
                "40.13h4: SlotSockets +20 Str must enter CalcChain.slotGemFlat and +3% critDmgPct!")
            assert(math.abs((dSS1.sim.critDmgGear or 0) - 3.0) < 0.01 and math.abs(dSS1.sim.critDmgMult - (2.0 * 1.03)) < 0.005,
                "40.13h5: SlotSockets head meta +3% critDmg must enter sim.critDmgMult (2.06)! got=" .. tostring(dSS1.sim.critDmgMult))
            assert(dSS1.slotSockets.bySlot[12] and dSS1.slotSockets.bySlot[12][1] and dSS1.slotSockets.bySlot[12][1].slotName == "Аксессуар 1",
                "40.13h6: Slot 12 must map to Аксессуар 1!")

            -- 2. Inactive meta (ASMSG_SSOCK_META met=0): meta stats dropped, normal slot gems stay active
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_SSOCK_META", "1:0:0:0", "WHISPER", UnitName("player"))
            local dSS2 = AP:CollectHeroStatsBreakdown({ diff = 0 })
            assert(dSS2.slotSockets.metaGem and dSS2.slotSockets.metaGem.active == false,
                "40.13h7: Head slot meta gem must be inactive when ASMSG_SSOCK_META met=0!")
            assert((dSS2.slotSockets.mods.critDmgPct or 0) == 0 and (dSS2.slotSockets.flat.crit or 0) == 0 and dSS2.slotSockets.flat.str == 20,
                "40.13h8: Inactive head meta must not add crit/critDmg, while +20 Str chest gem stays active!")

            -- 3. Meta with minor run speed in slot 0 must NOT inflate sim.runTotal (server does not apply it)
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_SSOCK_MAP", "0:0:41339;4:0:40111", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_SSOCK_META", "1:2:0:1", "WHISPER", UnitName("player"))
            local dSS3 = AP:CollectHeroStatsBreakdown({ diff = 0 })
            assert(dSS3.slotSockets.metaGem and dSS3.slotSockets.metaGem.metaRunNotApplied == true and dSS3.slotSockets.flat.ap == 42 and (dSS3.sim.runTotal or 0) == 0,
                "40.13h9: Slot meta minor run speed must set metaRunNotApplied=true and NOT inflate sim.runTotal! run=" .. tostring(dSS3.sim.runTotal))

            -- 4. Equipped helm meta requirement uses server ASMSG_SSOCK_META R/Y/B counts even when native hidden tooltip is grey
            _G.GetInventoryItemLink = function(_, sl)
                if sl == 1 then return "|cffa335ee|Hitem:24264:0:0:0:0:0:0:0:80|h[Капюшон Белого целителя]|h|r" end
                return nil
            end
            _G.GetItemGem = function(lk, g)
                if g == 1 and tostring(lk or ""):find("24264", 1, true) then
                    return "Стремительный алмаз небесного сияния", "|cff0070dd|Hitem:41339:0:0:0:0:0:0:0:80|h[Стремительный алмаз небесного сияния]|h|r"
                end
                return nil
            end
            tip.SetInventoryItem = function(_, _, sl)
                if sl == 1 then
                    SetSSRows({
                        { "Капюшон Белого целителя", 0.64, 0.21, 0.93 },
                        { "Требуется хотя бы 2 желтых камня", 0.5, 0.5, 0.5 },
                    })
                else
                    SetSSRows({})
                end
            end
            -- Server says 2 yellow gems -> equipped meta IS active despite grey native tooltip line
            local dSS4a = AP:CollectHeroStatsBreakdown({ diff = 0 })
            assert(dSS4a.gear.metaGem and dSS4a.gear.metaGem.active == true,
                "40.13h10: Equipped helm meta must stay active when server ASMSG_SSOCK_META reports y=2 >= 2!")
            -- Server says 1 yellow gem -> equipped meta IS inactive
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_SSOCK_META", "1:1:0:0", "WHISPER", UnitName("player"))
            local dSS4b = AP:CollectHeroStatsBreakdown({ diff = 0 })
            assert(dSS4b.gear.metaGem and dSS4b.gear.metaGem.active == false,
                "40.13h11: Equipped helm meta must turn inactive when server ASMSG_SSOCK_META reports y=1 < 2!")

            -- 5. UI renders cleanly across all 3 tabs and empty ASMSG_SSOCK_MAP clears cleanly
            AP:OpenStatsCalc("summary")
            AP:OpenStatsCalc("slots")
            AP:OpenStatsCalc("perks")
            _G.AP_StatsCalcFrame:Hide()
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_SSOCK_MAP", "", "WHISPER", UnitName("player"))
            local dSS5 = AP:CollectHeroStatsBreakdown({ diff = 0 })
            assert(dSS5.slotSockets.gemCount == 0 and dSS5.slotSockets.metaGem == nil,
                "40.13h12: Empty ASMSG_SSOCK_MAP must clear all slot socket gems!")

            -- Reset SlotSockets state cleanly so later suites see default clean state
            AP.statsCalc.slotSockets.loaded = false
            AP.statsCalc.slotSockets.map = {}
            AP.statsCalc.slotSockets.rawMap = ""
            AP.statsCalc.slotSockets.meta = { has = false, r = 0, y = 0, b = 0, met = false }
            AP.statsCalc.slotSockets.rawMeta = ""
            tip.NumLines, tip.SetInventoryItem, tip.SetHyperlink = prevNumL, prevSetInv, prevSetHyp
            _G.serverData, _G.Custom_SlotEnchant, _G.PearkProgress, _G.GetItemInfo, _G.GetInventoryItemLink, _G.GetItemGem = oSDh, oSEh, oPKh, oGIIh, oGILh, oGIGh
        end

        -- 40.13i: WoW-Prime UnitStat 2nd-return double-count fix, empty serverData={} Paragon fallback, hybrid caster detection & multi-return GetActiveTalentGroup
        do
            local oUSi, oUCi, oUAPi, oGSDi, oGSHi = _G.UnitStat, _G.UnitClass, _G.UnitAttackPower, _G.GetSpellBonusDamage, _G.GetSpellBonusHealing
            local oSDi, oPSTi, oPgi = _G.serverData, _G.ParagonStats, AP.paragon

            -- 1. WoW-Prime UnitStat quirk: 2nd return double-counts posBuff+negBuff (4972, 9754, 4782, 0 -> eff=4972, naked=190)
            --    Also test negative debuff (4872, 9554, 4782, -100 -> eff=4872, naked=190)
            _G.UnitClass = function() return "Паладин", "PALADIN" end
            _G.UnitAttackPower = function() return 1200, 0, 0 end
            _G.GetSpellBonusDamage = function() return 3500 end
            _G.GetSpellBonusHealing = function() return 3500 end
            _G.UnitStat = function(_, idx)
                if idx == 1 then return 500, 820, 320, 0 end        -- Str: eff=500, naked=180
                if idx == 2 then return 300, 500, 200, 0 end        -- Agi: eff=300, naked=100
                if idx == 3 then return 4972, 9754, 4782, 0 end     -- Sta: WoW-Prime exact Kami case (eff=4972, naked=190!)
                if idx == 4 then return 4500, 8820, 4320, 0 end     -- Int: Holy Paladin primary (eff=4500, naked=180)
                if idx == 5 then return 4872, 9554, 4782, -100 end  -- Spi with -100 debuff: eff=4872, naked=190
                return 0, 0, 0, 0
            end

            -- 2. Empty _G.serverData = {} (as initialized by Custom_Paragon.lua at load before ASMSG_PARAGON_DATA_RESPONSE)
            _G.serverData = {}
            _G.ParagonStats = nil
            AP.paragon = { loaded = true, level = 455, curXP = 100, maxXP = 1000 }

            local dI = AP:CollectHeroStatsBreakdown({ diff = 0, kings = false, motw = false, mightInt = true, procs = false })
            assert(dI.primary.sta.live == 4972 and dI.primary.sta.naked == 190,
                "40.13i1: WoW-Prime UnitStat must use 1st return (4972) and naked=190, NOT double-counted 2nd return 9754! live="
                .. tostring(dI.primary.sta.live) .. " naked=" .. tostring(dI.primary.sta.naked))
            assert(dI.primary.spi.live == 4872 and dI.primary.spi.naked == 190,
                "40.13i2: UnitStat with negative debuff (-100) must compute naked = eff - pos - neg = 190! live="
                .. tostring(dI.primary.spi.live) .. " naked=" .. tostring(dI.primary.spi.naked))
            assert(dI.paragon.available == true and dI.paragon.level == 455 and math.abs((dI.paragon.lvlBonusPct or 0) - 10.0) < 0.01,
                "40.13i3: Empty serverData={} must fall back to AP:GetParagonInfo() level=455 (+10%)! avail="
                .. tostring(dI.paragon.available) .. " lvl=" .. tostring(dI.paragon.level))
            assert(dI.isCaster == true,
                "40.13i4: Hybrid caster (Holy Paladin: Int=4500 > Str=500, SP=3500 > AP*0.6) must be detected as isCaster=true!")
            assert(dI.primary.int.sim > dI.primary.int.live and dI.sim.ap == 1200,
                "40.13i5: Hybrid caster with mightInt=true must simulate Arcane Intellect (+Int), NOT Blessing of Might (+687 AP)! ap="
                .. tostring(dI.sim.ap))

            -- 3. TalorianTP ServerHub multi-return GetActiveTalentGroup / GetSelectedCurrency guard
            local ttp = rawget(_G, "TalorianTP")
            if type(ttp) == "table" and type(ttp.serverHub) == "table" and type(ttp.serverHub.CaptureBuildPreset) == "function" then
                local oCTi = _G.C_Talent
                _G.C_Talent = {
                    GetActiveTalentGroup = function() return 3, 2 end, -- multi-return would break unguarded tonumber(fn())!
                    GetSelectedCurrency = function() return 2, 10 end,
                }
                local savedP = ttp.serverHub:CaptureBuildPreset(9, "MultiRetTest")
                assert(type(savedP) == "table" and savedP.specGroup == 3 and savedP.currencyIdx == 1,
                    "40.13i6: CaptureBuildPreset must safely parse multi-return C_Talent getters! spec="
                    .. tostring(savedP and savedP.specGroup) .. " cur=" .. tostring(savedP and savedP.currencyIdx))
                if type(ttp.serverHub.DeleteBuildPreset) == "function" then
                    ttp.serverHub:DeleteBuildPreset(9)
                end
                _G.C_Talent = oCTi
            end

            _G.UnitStat, _G.UnitClass, _G.UnitAttackPower, _G.GetSpellBonusDamage, _G.GetSpellBonusHealing = oUSi, oUCi, oUAPi, oGSDi, oGSHi
            _G.serverData, _G.ParagonStats, AP.paragon = oSDi, oPSTi, oPgi
        end

        -- 40.14: Unlearned Recipe Auction Scanning & Safe Auto-Buy (PrimeAH + Classic safety guards + UI + /ap aucrecipes)
        do
            local oGNSL, oGSLI, oGIIr, oGMon, oSAMr, oPFA = _G.GetNumSkillLines, _G.GetSkillLineInfo, _G.GetItemInfo, _G.GetMoney, _G.SendAddonMessage, _G.PrimeAuctionHouseFrame
            local oPAH = _G.PrimeAH
            local prevRecSet, prevNewSet, prevForgeSet = AP:GetSetting("aucBuyRecipes"), AP:GetSetting("aucBuyNew"), AP:GetSetting("aucBuyForge")
            local prevMaxP, prevGps, prevRes = AP:GetSetting("aucMaxPriceGold"), AP:GetSetting("aucMaxPerStatGold"), AP:GetSetting("aucReserveGold")

            -- Player has Tailoring (350) and Alchemy (450); Blacksmithing tested dynamically (starts nil, then 291, then 300)
            local bsSkill = nil
            local curHeroLvl = 80
            local oULr = _G.UnitLevel
            _G.UnitLevel = function() return curHeroLvl end
            _G.GetNumSkillLines = function() return bsSkill and 4 or 3 end
            _G.GetSkillLineInfo = function(i)
                if i == 1 then return "Профессии", 1 end
                if i == 2 then return "Портняжное дело", nil, nil, 350, 0, 0, 450 end
                if i == 3 then return "Алхимия", nil, nil, 450, 0, 0, 450 end
                if i == 4 and bsSkill then return "Кузнечное дело", nil, nil, bsSkill, 0, 0, 375 end
            end
            local profs = AP:GetPlayerProfessions()
            assert(profs.count == 2 and profs.bySub[2] and profs.bySub[2].rank == 350 and profs.bySub[6] and profs.bySub[6].rank == 450,
                "40.14a: GetPlayerProfessions must detect Tailoring(350) and Alchemy(450)! count=" .. tostring(profs.count))

            -- Mock recipe items (24309 Tailoring 375 too high, 12830 Blacksmithing 300 Heartseeker, 40001 Alchemy 400 ok, 40002 known, 40003 BS 400, 40004 uncached, 40005 expensive, 40006 req char lvl 75)
            local recMeta = {
                [12830] = { "Чертеж: пронзатель сердец", "|cff0070dd|Hitem:12830:0:0:0:0:0:0:0:80|h[Чертеж: пронзатель сердец]|h|r", 3, 63, 0, "Рецепты", "Кузнечное дело" },
                [24309] = { "Выкройка: штаны Белого целителя", "|cffa335ee|Hitem:24309:0:0:0:0:0:0:0:80|h[Выкройка: штаны Белого целителя]|h|r", 4, 70, 0, "Рецепты", "Портняжное дело" },
                [40001] = { "Рецепт: настой теста", "|cff0070dd|Hitem:40001:0:0:0:0:0:0:0:80|h[Рецепт: настой теста]|h|r", 3, 80, 0, "Рецепты", "Алхимия" },
                [40002] = { "Рецепт: уже известный эликсир", "|cff1eff00|Hitem:40002:0:0:0:0:0:0:0:80|h[Рецепт: уже известный эликсир]|h|r", 2, 70, 0, "Рецепты", "Алхимия" },
                [40003] = { "Чертеж: латы кузнеца", "|cff0070dd|Hitem:40003:0:0:0:0:0:0:0:80|h[Чертеж: латы кузнеца]|h|r", 3, 80, 0, "Рецепты", "Кузнечное дело" },
                [40005] = { "Рецепт: дорогой настой", "|cffa335ee|Hitem:40005:0:0:0:0:0:0:0:80|h[Рецепт: дорогой настой]|h|r", 4, 80, 0, "Рецепты", "Алхимия" },
                [40006] = { "Рецепт: эликсир 75 уровня", "|cff0070dd|Hitem:40006:0:0:0:0:0:0:0:80|h[Рецепт: эликсир 75 уровня]|h|r", 3, 75, 75, "Рецепты", "Алхимия" },
            }
            local rec40001Known = false
            _G.GetItemInfo = function(q)
                local id = AP.ExtractItemId(q)
                if id == 40004 then return nil end
                local m = id and recMeta[id]
                if m then return m[1], m[2], m[3], m[4], m[5], m[6], m[7], 1, "", "Interface\\Icons\\INV_Scroll_03" end
                return oGIIr and oGIIr(q) or nil
            end

            -- Hook AP_RecipeScanTip tooltips
            local origCF = _G.CreateFrame
            local rLines = {}
            local function SetRecLines(rows)
                rLines = rows
                for i = 1, 14 do
                    local fn = "AP_RecipeScanTipTextLeft" .. i
                    _G[fn] = _G[fn] or {}
                    local row = rows[i]
                    _G[fn].GetText = function() return row and row[1] or nil end
                    _G[fn].GetTextColor = function()
                        if not row then return 1, 1, 1 end
                        return row[2] or 1, row[3] or 1, row[4] or 1
                    end
                end
            end
            local function WireRecTip(rt)
                if not rt or rt._ap4014Wired then return end
                rt._ap4014Wired = true
                rt.NumLines = function() return #rLines end
                rt.SetHyperlink = function(_, lnk)
                    local id = AP.ExtractItemId(lnk)
                    if id == 12830 then
                        local lowBS = (not bsSkill) or (bsSkill < 300)
                        SetRecLines({
                            { "Чертеж: пронзатель сердец", 0.0, 0.44, 0.87 },
                            { "Требуется: Кузнечное дело (300)", lowBS and 1.0 or 1.0, lowBS and 0.12 or 1.0, lowBS and 0.12 or 1.0 },
                            { "Использование: Обучает изготовлению пронзателя сердец.", 0.0, 1.0, 0.0 },
                            { "Пронзатель сердец", 0.0, 0.44, 0.87 },
                            { "Становится персональным при получении", 1.0, 1.0, 1.0 },
                            { "Требуется уровень: 58", 1.0, 1.0, 1.0 },
                        })
                    elseif id == 24309 then
                        SetRecLines({
                            { "Выкройка: штаны Белого целителя", 0.64, 0.21, 0.93 },
                            { "Требуется: Портняжное дело (375)", 1.0, 0.12, 0.12 },
                            { "Использование: Обучает пошиву штанов Белого целителя.", 0.0, 1.0, 0.0 },
                        })
                    elseif id == 40001 then
                        local rows = {
                            { "Рецепт: настой теста", 0.0, 0.44, 0.87 },
                            { "Требуется: Алхимия (400)", 1.0, 1.0, 1.0 },
                            { "Использование: Обучает приготовлению настоя теста.", 0.0, 1.0, 0.0 },
                        }
                        if rec40001Known then rows[#rows + 1] = { "Уже известно", 1.0, 0.12, 0.12 } end
                        SetRecLines(rows)
                    elseif id == 40002 then
                        SetRecLines({
                            { "Рецепт: уже известный эликсир", 0.12, 1.0, 0.0 },
                            { "Требуется: Алхимия (300)", 1.0, 1.0, 1.0 },
                            { "Уже известно", 1.0, 0.12, 0.12 },
                            { "Использование: Обучает приготовлению.", 0.0, 1.0, 0.0 },
                        })
                    elseif id == 40003 then
                        SetRecLines({
                            { "Чертеж: латы кузнеца", 0.0, 0.44, 0.87 },
                            { "Требуется: Кузнечное дело (400)", 1.0, 0.12, 0.12 },
                            { "Использование: Обучает ковке лат.", 0.0, 1.0, 0.0 },
                        })
                    elseif id == 40005 then
                        SetRecLines({
                            { "Рецепт: дорогой настой", 0.64, 0.21, 0.93 },
                            { "Требуется: Алхимия (450)", 1.0, 1.0, 1.0 },
                            { "Использование: Обучает приготовлению дорогого настоя.", 0.0, 1.0, 0.0 },
                        })
                    elseif id == 40006 then
                        local lowLvl = curHeroLvl < 75
                        SetRecLines({
                            { "Рецепт: эликсир 75 уровня", 0.0, 0.44, 0.87 },
                            { "Требуется: Алхимия (350)", 1.0, 1.0, 1.0 },
                            { "Требуется уровень: 75", 1.0, lowLvl and 0.12 or 1.0, lowLvl and 0.12 or 1.0 },
                            { "Использование: Обучает приготовлению эликсира.", 0.0, 1.0, 0.0 },
                        })
                    else
                        SetRecLines({})
                    end
                end
            end
            _G.CreateFrame = function(ft, nm, par, tmpl)
                local f = origCF(ft, nm, par, tmpl)
                if nm == "AP_RecipeScanTip" then WireRecTip(f) end
                return f
            end
            if _G.AP_RecipeScanTip then WireRecTip(_G.AP_RecipeScanTip) end
            AP:InvalidateRecipeKnownCache()

            -- 40.14b: Toggle OFF -> recipes ignored; toggle ON -> ONLY learnable unlearned recipes for player's profs & skill/level included!
            AP:SetSetting("aucBuyRecipes", false)
            assert(AP:BuildAuctionCandidate(40001, 0, 500000, 1, false, "Настой", 3, { class = 9 }) == nil,
                "40.14b1: With aucBuyRecipes=false, recipe must NOT be returned!")
            AP:SetSetting("aucBuyRecipes", true)
            assert(AP:BuildAuctionCandidate(24309, 0, 500000, 1, false, "Выкройка", 4, { class = 9 }) == nil,
                "40.14b2: Unlearnable recipe (Tailoring 375 > player 350) MUST be excluded!")
            -- Exact user repro: Blacksmithing 291/375 cannot learn Heartseeker (300); at 300/375 it IS learnable (even if crafted preview says BoP!)
            bsSkill = 291
            AP:InvalidateRecipeKnownCache()
            assert(AP:BuildAuctionCandidate(12830, 0, 200000, 1, false, "Чертеж: пронзатель сердец", 3, { class = 9 }) == nil,
                "40.14b2b: Blacksmithing 300 recipe must NOT be offered/bought at skill 291!")
            bsSkill = 300
            AP:InvalidateRecipeKnownCache()
            local cHeart = AP:BuildAuctionCandidate(12830, 0, 200000, 1, false, "Чертеж: пронзатель сердец", 3, { class = 9 })
            assert(cHeart and cHeart.isRecipe and cHeart.recipeProfSub == 4 and cHeart.recipeReqSkill == 300 and cHeart.recipeSkillLow == false,
                "40.14b2c: At skill 300, Heartseeker recipe MUST be learnable even when crafted item preview is BoP!")
            bsSkill = nil
            AP:InvalidateRecipeKnownCache()
            -- Character level guard: recipe req lvl 75 at hero lvl 60 -> excluded; at lvl 80 -> included
            curHeroLvl = 60
            AP:InvalidateRecipeKnownCache()
            assert(AP:BuildAuctionCandidate(40006, 0, 100000, 1, false, "Эликсир 75", 3, { class = 9 }) == nil,
                "40.14b2d: Recipe requiring char level 75 must be excluded for level 60 player!")
            curHeroLvl = 80
            AP:InvalidateRecipeKnownCache()
            local cAlch = AP:BuildAuctionCandidate(40001, 0, 300000, 1, false, "Настой", 3, { class = 9 })
            assert(cAlch and cAlch.isRecipe and cAlch.recipeProfSub == 6 and cAlch.recipeSkillLow == false,
                "40.14b3: Unlearned Alchemy 400 recipe must be included with recipeSkillLow=false!")
            assert(AP:BuildAuctionCandidate(40002, 0, 100000, 1, false, "Известный", 2, { class = 9 }) == nil,
                "40.14b4: Already known recipe ('Уже известно') must be excluded!")
            assert(AP:BuildAuctionCandidate(40003, 0, 100000, 1, false, "Кузнец", 3, { class = 9 }) == nil,
                "40.14b5: Recipe for profession player does NOT have (Blacksmithing) must be excluded!")
            local cUnc = AP:BuildAuctionCandidate(40004, 0, 100000, 1, false, "Некэш рец.", 2, { class = 9 })
            assert(cUnc and cUnc.isRecipe and cUnc.uncachedMeta == true,
                "40.14b6: Uncached recipe must be flagged uncachedMeta=true!")

            -- 40.14c: EvaluateAuctionAutoBuy safety checks (ignores maxPerStatCopper, enforces maxPrice/reserve/uncached/known/skill_low/level_low)
            local evOpts = {
                maxPriceCopper = 100 * 10000, -- 100g max
                maxPerStatCopper = 5 * 10000, -- 5g/stat active for gear -> must NOT block recipes!
                reserveCopper = 500 * 10000,  -- 500g reserve
                buyNew = false, buyForge = false, buyRecipes = true, skipOwned = true,
                money = 2000 * 10000,
            }
            local okAl, codeAl = AP:EvaluateAuctionAutoBuy(cAlch, evOpts)
            assert(okAl == true and codeAl == "ok", "40.14c1: Cheap unlearned recipe must pass even with maxPerStatCopper set! got=" .. tostring(codeAl))
            local okUnc, codeUnc = AP:EvaluateAuctionAutoBuy(cUnc, evOpts)
            assert(okUnc == false and codeUnc == "uncached", "40.14c2: Uncached recipe must NEVER be auto-bought! got=" .. tostring(codeUnc))
            local cExp = AP:BuildAuctionCandidate(40005, 0, 300 * 10000, 1, false, "Дорогой", 4, { class = 9 })
            local okExp, codeExp = AP:EvaluateAuctionAutoBuy(cExp, evOpts)
            assert(okExp == false and codeExp == "over_max_price", "40.14c3: Recipe over maxPriceGold must be blocked! got=" .. tostring(codeExp))
            -- Direct defense-in-depth: stale candidate with low skill or low char level MUST be blocked by EvaluateAuctionAutoBuy!
            local okSkLow, codeSkLow = AP:EvaluateAuctionAutoBuy({ itemId = 12830, isRecipe = true, buyout = 50000, recipeProfSub = 4, recipeReqSkill = 300, recipeMySkill = 291, recipeSkillLow = true }, evOpts)
            assert(okSkLow == false and codeSkLow == "skill_low", "40.14c3b: EvaluateAuctionAutoBuy must block recipeSkillLow! got=" .. tostring(codeSkLow))
            local okLvLow, codeLvLow = AP:EvaluateAuctionAutoBuy({ itemId = 40006, isRecipe = true, buyout = 50000, recipeProfSub = 6, recipeReqSkill = 350, recipeReqLevel = 75, recipeLevelLow = true }, evOpts)
            assert(okLvLow == false and codeLvLow == "level_low", "40.14c3c: EvaluateAuctionAutoBuy must block recipeLevelLow! got=" .. tostring(codeLvLow))
            -- If recipe becomes known mid-session, EvaluateAuctionAutoBuy must block it immediately!
            rec40001Known = true
            AP:InvalidateRecipeKnownCache()
            local okKn, codeKn = AP:EvaluateAuctionAutoBuy(cAlch, evOpts)
            assert(okKn == false and codeKn == "known_recipe", "40.14c4: Newly learned recipe must immediately return known_recipe! got=" .. tostring(codeKn))
            rec40001Known = false
            AP:InvalidateRecipeKnownCache()

            -- 40.14d: End-to-end PrimeAH Recipe-only scan + 2-step verified auto-buy + /ap aucrecipes
            local sentAH = {}
            _G.SendAddonMessage = function(p, m)
                if type(p) == "string" and p:find("^ACMSG_AH_") then sentAH[#sentAH + 1] = { p = p, m = m } end
            end
            _G.GetMoney = function() return 2000 * 10000 end
            _G.PrimeAuctionHouseFrame = CreateFrame("Frame", "PrimeAuctionHouseFrame_4014")
            _G.PrimeAuctionHouseFrame:Show()
            _G.PrimeAH = { frame = _G.PrimeAuctionHouseFrame, serverOk = true, panels = {} }
            AP:SetSetting("aucBuyNew", false)
            AP:SetSetting("aucBuyForge", false)
            AP:SetSetting("aucBuyRecipes", true)
            AP:SetSetting("aucMaxPriceGold", 100)
            AP:SetSetting("aucMaxPerStatGold", 5)
            AP:SetSetting("aucReserveGold", 500)
            AP:ResetAuctionSession()

            assert(AP:StartAuctionScan() == true, "40.14d1: Recipe-only StartAuctionScan must start cleanly!")
            _G._TIME = _G._TIME + 1.0
            for _, fr in ipairs(_G._FRAMES or {}) do
                if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.5) end
            end
            assert(#sentAH == 1 and sentAH[1].p == "ACMSG_AH_SEARCH" and sentAH[1].m:find("126\t0\t9:", 1, true),
                "40.14d2: Recipe-only scan must send 1 search pass with qmask=126 and class 9 prof filter! got=" .. tostring(sentAH[1] and sentAH[1].m))
            local seqS = AP.aucEngine.curSeq
            -- Server returns 1 unlearned Alchemy recipe (30g), 1 already-known recipe (10g), 1 expensive recipe (300g)
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seqS .. "\t40001\t0\t300000\t1\t0\t3\t0\t80\t9\t0\tРецепт: настой теста", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seqS .. "\t40002\t0\t100000\t1\t0\t2\t0\t70\t9\t0\tРецепт: уже известный эликсир", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SR", seqS .. "\t40005\t0\t3000000\t1\t0\t4\t0\t80\t9\t0\tРецепт: дорогой настой", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_SE", seqS .. "\t3\t3\tok", "WHISPER", UnitName("player"))
            local eligR, _, _, recCnt = AP:GetAuctionAutoBuyPreview()
            assert(#eligR == 1 and recCnt == 1 and eligR[1].itemId == 40001,
                "40.14d3: Auto-buy preview must select ONLY 40001 (30g unlearned)! got=" .. tostring(#eligR))

            sentAH = {}
            assert(AP:StartAuctionAutoBuy() == true, "40.14d4: StartAuctionAutoBuy for recipe must start!")
            _G._TIME = _G._TIME + 1.0
            for _, fr in ipairs(_G._FRAMES or {}) do
                if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.5) end
            end
            assert(#sentAH == 1 and sentAH[1].p == "ACMSG_AH_ITEMS", "40.14d5: Must fetch live lots via ACMSG_AH_ITEMS before buying recipe!")
            local seqI = AP.aucEngine.curSeq
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT", seqI .. "\t77001\t1\t300000\t300000\t300000\t4\t0\t0\t0\t0", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", seqI .. "\t1\tok", "WHISPER", UnitName("player"))
            _G._TIME = _G._TIME + 1.0
            for _, fr in ipairs(_G._FRAMES or {}) do
                if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.5) end
            end
            assert(#sentAH == 2 and sentAH[2].p == "ACMSG_AH_BID" and sentAH[2].m == "77001\t300000",
                "40.14d6: Must send ACMSG_AH_BID for verified 30g recipe lot 77001! got=" .. tostring(sentAH[2] and sentAH[2].m))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t1\tok", "WHISPER", UnitName("player"))
            assert(AP.aucEngine.boughtCount == 1 and AP.aucEngine.sessionBought["recipe:40001"] == true,
                "40.14d7: Purchased recipe must increment boughtCount and record recipe:40001 in sessionBought!")

            -- Slash command /ap aucrecipes toggle
            SlashCmdList["ATTUNEPARSER"]("aucrecipes off")
            assert(AP:GetSetting("aucBuyRecipes") == false, "40.14d8: /ap aucrecipes off must disable aucBuyRecipes!")
            SlashCmdList["ATTUNEPARSER"]("aucrecipes on")
            assert(AP:GetSetting("aucBuyRecipes") == true, "40.14d9: /ap aucrecipes on must enable aucBuyRecipes!")

            -- Cleanup 40.14
            _G.CreateFrame = origCF
            AP:StopAuctionEngine("cleanup", true)
            AP:ResetAuctionSession()
            _G.PrimeAuctionHouseFrame:Hide()
            _G.PrimeAuctionHouseFrame, _G.PrimeAH = oPFA, oPAH
            _G.UnitLevel = oULr
            _G.GetNumSkillLines, _G.GetSkillLineInfo, _G.GetItemInfo, _G.GetMoney, _G.SendAddonMessage = oGNSL, oGSLI, oGIIr, oGMon, oSAMr
            AP:SetSetting("aucBuyRecipes", prevRecSet)
            AP:SetSetting("aucBuyNew", prevNewSet)
            AP:SetSetting("aucBuyForge", prevForgeSet)
            AP:SetSetting("aucMaxPriceGold", prevMaxP)
            AP:SetSetting("aucMaxPerStatGold", prevGps)
            AP:SetSetting("aucReserveGold", prevRes)
            AP:InvalidateRecipeKnownCache()
        end

        -- 40.15: Non-Full-Titan duplicate buying (hover '-' -> 'Дубль' button + 'До Титана' opt-in auto-buy + /ap auctitan)
        do
            local prevTitan = AP:GetSetting("aucBuyToTitan")
            local prevMaxP, prevRes = AP:GetSetting("aucMaxPriceGold"), AP:GetSetting("aucReserveGold")
            local oPFA2, oPAH2, oSAM2, oGM2 = _G.PrimeAuctionHouseFrame, _G.PrimeAH, _G.SendAddonMessage, _G.GetMoney

            -- Non-Full-Titan [Пров.] item (doneTier=0 Ordinary 20%, remainStats=92 up to Titan 90%, buyout=199g)
            local nonTitanIt = {
                itemId = 37111, name = "Набедренники озверения", quality = 3, ilvl = 130,
                link = "item:37111:0:0:0:0:0:0:0", randProp = 0, sfx = 0, dedupKey = "37111",
                isNew = false, isCompleted = false, doneTier = 0, doneTierName = "Обычный", curPct = 20,
                lotTier = nil, lotTierName = "Ковка (Обычный)", needsForgeCheck = true,
                gainNowPct = 0, gainNowStats = 0, remainStats = 92, coreStatsSum = 132,
                buyout = 199 * 10000, own = false, commodity = false, isBlacklisted = false, ownedWhere = nil,
            }
            local fullTitanIt = {
                itemId = 37112, name = "Фул Титан вещь", quality = 4, ilvl = 200,
                dedupKey = "37112", isNew = false, isCompleted = true, doneTier = 3, curPct = 90,
                needsForgeCheck = true, gainNowPct = 0, gainNowStats = 0, remainStats = 0, buyout = 10 * 10000,
            }

            -- 40.15a: Default aucBuyToTitan=false keeps unverified_forge protection in batch Auto-Buy
            local optsOff = { maxPriceCopper = 250 * 10000, reserveCopper = 500 * 10000, buyNew = true, buyForge = true, buyToTitan = false, skipOwned = true, money = 2000 * 10000 }
            local okOff, codeOff = AP:EvaluateAuctionAutoBuy(nonTitanIt, optsOff)
            assert(okOff == false and codeOff == "unverified_forge", "40.15a1: Default aucBuyToTitan=false must keep unverified_forge block! got=" .. tostring(codeOff))

            -- 40.15b: With aucBuyToTitan=true, non-Full-Titan item passes, Full Titan & over-price still blocked
            local optsOn = { maxPriceCopper = 250 * 10000, reserveCopper = 500 * 10000, buyNew = true, buyForge = true, buyToTitan = true, skipOwned = true, money = 2000 * 10000 }
            local okOn, codeOn = AP:EvaluateAuctionAutoBuy(nonTitanIt, optsOn)
            assert(okOn == true and codeOn == "ok", "40.15b1: aucBuyToTitan=true must allow buying non-Full-Titan item! got=" .. tostring(codeOn))
            local okFull, codeFull = AP:EvaluateAuctionAutoBuy(fullTitanIt, optsOn)
            assert(okFull == false and codeFull == "done", "40.15b2: Full Titan item (isCompleted=true) must NEVER be bought even with aucBuyToTitan=true!")
            local optsCheapCap = { maxPriceCopper = 100 * 10000, reserveCopper = 500 * 10000, buyToTitan = true, money = 2000 * 10000 }
            local okCap, codeCap = AP:EvaluateAuctionAutoBuy(nonTitanIt, optsCheapCap)
            assert(okCap == false and codeCap == "over_max_price", "40.15b3: aucBuyToTitan must strictly obey maxPriceGold!")

            -- 40.15c: UI hover on '-' button turns it into 'Дубль', clicking buys 1 verified copy (with price-spike check!)
            _G.PrimeAuctionHouseFrame = CreateFrame("Frame", "PrimeAuctionHouseFrame_4015")
            _G.PrimeAuctionHouseFrame:Show()
            _G.PrimeAH = { frame = _G.PrimeAuctionHouseFrame, serverOk = true, panels = {} }
            _G.GetMoney = function() return 2000 * 10000 end
            local sent4015 = {}
            _G.SendAddonMessage = function(p, m)
                if type(p) == "string" and p:find("^ACMSG_AH_") then sent4015[#sent4015 + 1] = { p = p, m = m } end
            end
            AP:SetSetting("aucBuyToTitan", false)
            AP:SetSetting("aucFrameOpen", true)
            AP:ResetAuctionSession()
            AP.aucEngine.hasScan = true
            AP.aucEngine.scanResults = { nonTitanIt }
            local origGetActive = AP.GetActiveAuctionCandidates
            AP.GetActiveAuctionCandidates = function() return { nonTitanIt } end
            AP:RefreshAuctionHelper()
            AP.GetActiveAuctionCandidates = origGetActive
            local af = _G.AP_AuctionFrame
            assert(af and af.chkTitan and af.rows and af.rows[1] and af.rows[1].buyBtn, "40.15c1: AP_AuctionFrame must render chkTitan and row 1 buyBtn!")
            local r1 = af.rows[1]
            assert(r1._isDupDash == true and (r1.buyBtn._enabled ~= false) and r1.buyBtn.label:GetText():find("-", 1, true),
                "40.15c2: Unverified non-Full-Titan row must show enabled '-' dup-dash button!")
            r1.buyBtn._scripts.OnEnter(r1.buyBtn)
            assert(r1.buyBtn.label:GetText():find("Дубль", 1, true),
                "40.15c3: Hovering '-' button must reveal 'Дубль'! got=" .. tostring(r1.buyBtn.label:GetText()))
            r1.buyBtn._scripts.OnLeave(r1.buyBtn)
            assert(r1.buyBtn.label:GetText():find("-", 1, true), "40.15c4: Leaving '-' button must restore '-'!")

            -- Click 'Дубль' -> sends ACMSG_AH_ITEMS -> live lot at 199g passes -> sends ACMSG_AH_BID -> completes!
            r1.buyBtn._scripts.OnClick(r1.buyBtn)
            _G._TIME = _G._TIME + 1.0
            for _, fr in ipairs(_G._FRAMES or {}) do
                if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.5) end
            end
            assert(#sent4015 == 1 and sent4015[1].p == "ACMSG_AH_ITEMS", "40.15c5: Clicking '-' / 'Дубль' must fetch live lots via ACMSG_AH_ITEMS!")
            local sq = AP.aucEngine.curSeq
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT", sq .. "\t88001\t1\t1990000\t1990000\t1990000\t4\t0\t0\t0\t0", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", sq .. "\t1\tok", "WHISPER", UnitName("player"))
            _G._TIME = _G._TIME + 1.0
            for _, fr in ipairs(_G._FRAMES or {}) do
                if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.5) end
            end
            assert(#sent4015 == 2 and sent4015[2].p == "ACMSG_AH_BID" and sent4015[2].m == "88001\t1990000",
                "40.15c6: Verified duplicate buy must send ACMSG_AH_BID for 88001 at 199g!")
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t1\tok", "WHISPER", UnitName("player"))
            assert(AP.aucEngine.boughtCount == 1, "40.15c7: Duplicate buy must succeed and increment boughtCount!")

            -- Slash command /ap auctitan
            SlashCmdList["ATTUNEPARSER"]("auctitan on")
            assert(AP:GetSetting("aucBuyToTitan") == true, "40.15d1: /ap auctitan on must enable aucBuyToTitan!")
            SlashCmdList["ATTUNEPARSER"]("auctitan off")
            assert(AP:GetSetting("aucBuyToTitan") == false, "40.15d2: /ap auctitan off must disable aucBuyToTitan!")

            -- Cleanup 40.15
            AP:StopAuctionEngine("cleanup", true)
            AP:ResetAuctionSession()
            AP.aucEngine.hasScan = false
            AP.aucEngine.scanResults = nil
            _G.PrimeAuctionHouseFrame:Hide()
            _G.PrimeAuctionHouseFrame, _G.PrimeAH, _G.SendAddonMessage, _G.GetMoney = oPFA2, oPAH2, oSAM2, oGM2
            AP:SetSetting("aucBuyToTitan", prevTitan)
            AP:SetSetting("aucMaxPriceGold", prevMaxP)
            AP:SetSetting("aucReserveGold", prevRes)
        end

        -- 40.16: DK Sigil RELIC_CLASS[10] + allowCls=-1 stub filtering (server status, color-stripped tooltip, stale aCache & Explorer)
        do
            local oUC, oGII, oCAIS = _G.UnitClass, _G.GetItemInfo, _G.CustomAttuneItemStatus
            local oTip = _G.AttuneParserScanTip
            local oSetHL = oTip and oTip.SetHyperlink
            local oNumL = oTip and oTip.NumLines
            local oClearL = oTip and oTip.ClearLines
            local curCls = "DRUID"
            _G.UnitClass = function() return curCls, curCls end
            AP:InvalidateCaches(false)

            -- 40.16a: DK Sigils (50459 Печать повешенного, 50462 Печать костяного грифона, sub=10, inv=28, allowCls=32767)
            for _, testCls in ipairs({ "DRUID", "PALADIN", "WARRIOR", "MAGE", "SHAMAN", "PRIEST" }) do
                curCls = testCls
                AP:InvalidateCaches(false)
                local u1, a1, r1 = AP:CanHeroAbsorb(50459)
                local u2, a2, r2 = AP:CanHeroAbsorb(50462)
                assert(u1 == false and a1 == true and r1 == "relic",
                    "40.16a1: DK Sigil 50459 must be rejected as relic for " .. testCls .. "! got=" .. tostring(u1) .. "," .. tostring(r1))
                assert(u2 == false and a2 == true and r2 == "relic",
                    "40.16a2: DK Sigil 50462 must be rejected as relic for " .. testCls .. "! got=" .. tostring(u2) .. "," .. tostring(r2))
            end
            curCls = "DEATHKNIGHT"
            AP:InvalidateCaches(false)
            local uDK1 = AP:CanHeroAbsorb(50459)
            local uDK2 = AP:CanHeroAbsorb(50462)
            assert(uDK1 == true and uDK2 == true, "40.16a3: DK Sigils 50459/50462 must remain usable for DEATHKNIGHT!")

            -- 40.16b: Warrior T10 stub (51219, allowCls=-1, cls=4, sub=4, inv=5) WITH pre-existing poisoned 0-stat SV entry
            curCls = "PALADIN"
            AttuneParserDB = AttuneParserDB or {}
            AttuneParserDB.itemStats = AttuneParserDB.itemStats or {}
            AttuneParserDB.itemClassMask = AttuneParserDB.itemClassMask or {}
            local prevSV51219 = AttuneParserDB.itemStats[51219]
            local prevCM51219 = AttuneParserDB.itemClassMask[51219]
            local prevData51219 = AP.Data and AP.Data.Items and AP.Data.Items[51219]
            if AP.Data and AP.Data.Items then
                AP.Data.Items[51219] = "4|4|5|4|264|80|0|0|0|4812|-1|0||Освященная кираса имирьярского повелителя"
            end
            AttuneParserDB.itemStats[51219] = { name = "Освященная кираса имирьярского повелителя", q = 4, ilvl = 264, inv = 5, eqLoc = "INVTYPE_CHEST", coreSum = 0, stats = {}, allowCls = -1 }
            AttuneParserDB.itemClassMask[51219] = nil
            AP:InvalidateCaches(false)

            -- Case 1: Uncached (GetItemInfo returns nil) -> must NOT freeze stale usable=true in absorbCache!
            local mockCached = false
            _G.GetItemInfo = function(arg)
                local id = AP.ExtractItemId(arg)
                if id == 51219 and mockCached then
                    return "Освященная кираса имирьярского повелителя", "|cffa335ee|Hitem:51219:0:0:0:0:0:0:0:80|h[Освященная кираса имирьярского повелителя]|h|r", 4, 264, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "Interface\\Icons\\INV_Chest_Plate_26"
                end
                if id == 51219 then return nil end
                return oGII(arg)
            end
            _G.CustomAttuneItemStatus = function(eid)
                if eid == 51219 then return 0, true, 0, true end
                return oCAIS and oCAIS(eid) or 0, false, 0, true
            end
            local uUnc = AP:CanHeroAbsorb(51219)
            assert(uUnc == true, "40.16b1: Uncached stub 51219 returns optimistic true before WDB load")
            assert(AP._mem.absorbCache()[51219] == nil,
                "40.16b2: Uncached allowCls=-1 stub MUST NOT freeze usable=true in absorbCache!")

            -- Case 2: Now cached -> CanHeroAbsorb(51219) WITH link=nil MUST invoke CustomAttuneItemStatus and reject Paladin!
            mockCached = true
            local uPalSrv, accPalSrv, rsnPalSrv = AP:CanHeroAbsorb(51219)
            assert(uPalSrv == false and accPalSrv == true and rsnPalSrv == "class",
                "40.16b3: Cached stub 51219 with statsKnown=true & allowCls=-1 must still check CustomAttuneItemStatus! got=" .. tostring(uPalSrv) .. "," .. tostring(rsnPalSrv))

            -- Case 3: Standalone/offline (CustomAttuneItemStatus == nil) -> color-coded tooltip '|cffff2020Классы: Воин|r' parses allowCls=1 & persists itemClassMask!
            _G.CustomAttuneItemStatus = nil
            AttuneParserDB.itemClassMask[51219] = nil
            AP:InvalidateCaches(false)
            local fakeLines = {
                "Освященная кираса имирьярского повелителя",
                "Становится персональным при получении",
                "|cffff2020Классы: Воин|r",
                "Уровень предмета: 264",
            }
            if oTip then
                oTip.ClearLines = function(self) self._fakeN = 0 end
                oTip.SetHyperlink = function(self, lk)
                    if tostring(lk or ""):find("51219", 1, true) then
                        self._fakeN = #fakeLines
                        for idx, line in ipairs(fakeLines) do
                            local fn = "AttuneParserScanTipTextLeft" .. idx
                            if not _G[fn] then _G[fn] = self:CreateFontString(fn, "OVERLAY", "GameFontNormal") end
                            _G[fn]:SetText(line)
                        end
                    else
                        self._fakeN = 0
                    end
                end
                oTip.NumLines = function(self) return self._fakeN or 0 end
            end
            local uPalTip, accPalTip, rsnPalTip = AP:CanHeroAbsorb(51219)
            assert(uPalTip == false and accPalTip == true and rsnPalTip == "class",
                "40.16b4: Color-coded tooltip '|cffff2020Классы: Воин|r' must reject PALADIN offline! got=" .. tostring(uPalTip) .. "," .. tostring(rsnPalTip))
            assert(AttuneParserDB.itemClassMask[51219] == 1,
                "40.16b5: Parsed Warrior class mask (1) must persist in AttuneParserDB.itemClassMask[51219]! got=" .. tostring(AttuneParserDB.itemClassMask[51219]))

            -- Case 4: Next login (GetItemInfo == nil again) -> persisted itemClassMask[51219]=1 rejects PALADIN instantly, accepts WARRIOR!
            mockCached = false
            AP:InvalidateCaches(false)
            local uPalCold = AP:CanHeroAbsorb(51219)
            assert(uPalCold == false, "40.16b6: Persisted itemClassMask[51219]=1 must reject PALADIN even before GetItemInfo caches!")
            curCls = "WARRIOR"
            AP:InvalidateCaches(false)
            local uWarCold = AP:CanHeroAbsorb(51219)
            assert(uWarCold == true, "40.16b7: Warrior T10 51219 must remain usable for WARRIOR!")

            -- 40.16c: ICC ZoneAnalysis for DRUID and PALADIN excludes DK Sigils (50459, 50462) and Warrior T10 (51219)
            curCls = "DRUID"
            AP:InvalidateCaches(false)
            local zaDruid = AP:GetZoneAnalysis(4812, { scope = "hero" })
            assert(zaDruid and zaDruid.totalPool and zaDruid.totalPool > 0, "40.16c1: ICC ZoneAnalysis for DRUID must succeed")
            -- Standalone Explorer check (if no TalorianTP): OpenInstanceItems(4812) must not list 50459 or 50462
            if not _G.TalorianTP then
                AP:OpenInstanceItems(4812)
                local ifr = _G.AP_InstanceExplorerFrame
                if ifr and ifr:IsShown() and ifr.itemRows then
                    for _, row in ipairs(ifr.itemRows) do
                        if row:IsShown() and row.itemData then
                            assert(row.itemData.id ~= 50459 and row.itemData.id ~= 50462,
                                "40.16c2: Standalone ICC Explorer for DRUID must NOT show DK Sigil #" .. tostring(row.itemData.id))
                        end
                    end
                    ifr:Hide()
                end
            end

            -- Restore 40.16 mocks
            if oTip then
                oTip.SetHyperlink = oSetHL
                oTip.NumLines = oNumL
                oTip.ClearLines = oClearL
            end
            if AP.Data and AP.Data.Items then
                AP.Data.Items[51219] = prevData51219
            end
            AttuneParserDB.itemStats[51219] = prevSV51219
            AttuneParserDB.itemClassMask[51219] = prevCM51219
            _G.UnitClass, _G.GetItemInfo, _G.CustomAttuneItemStatus = oUC, oGII, oCAIS
            AP:InvalidateCaches(false)
        end

        -- 40.17: ItemBank Auto-Put completeness (BoE & green/blue independent of AutoSwap) + fast startup/pacing + Valdris take guard
        do
            local oGNS, oGIL, oGIIp, oGInf, oCAISp, oSAMp, oGAS = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetItemInfo, _G.GetContainerItemInfo, _G.CustomAttuneItemStatus, _G.SendAddonMessage, AP.GetAutoSwapSummary
            local oWarm = AP.serverSync._ibWarmCache
            local oIB = _G.PRIME_ItemBank
            local prevPutOn, prevPutMode = AP:GetSetting("ibAutoPut"), AP:GetSetting("ibAutoPutMode")
            local ibPut = AP.serverSync.ibPut

            -- Mock AutoSwap with boeAllowed=false & qualMask=16 (Epic only) -> Auto-Put MUST still deposit BoE Green & Blue items!
            AP.GetAutoSwapSummary = function() return { on = true, boeAllowed = false, qualMask = 16 } end
            _G.PRIME_ItemBank = { items = {}, cap = 200 }
            local warmCalls = 0
            AP.serverSync._ibWarmCache = function() warmCalls = warmCalls + 1 end
            local bag4017 = {
                [0] = {
                    [1] = "|cffffffff|Hitem:6948:0:0:0:0:0:0:0|h[Камень возвращения]|h|r", -- Hearthstone (equipLoc="")
                    [2] = "|cff1eff00|Hitem:77101:0:0:0:0:0:0:0|h[Зеленый BoE шлем]|h|r",   -- Green BoE unabsorbed!
                    [3] = "|cff0070dd|Hitem:77102:0:0:0:0:0:0:0|h[Синий BoE пояс]|h|r",    -- Blue BoE unabsorbed!
                },
            }
            _G.GetContainerNumSlots = function(b) return (b == 0) and 4 or 0 end
            _G.GetContainerItemLink = function(b, s) return bag4017[b] and bag4017[b][s] end
            _G.GetContainerItemInfo = function(b, s) if bag4017[b] and bag4017[b][s] then return "ic", 1, false end end
            _G.GetItemInfo = function(arg)
                local id = AP.ExtractItemId(arg)
                if id == 6948 then return "Камень возвращения", bag4017[0][1], 1, 1, 0, "Разное", "Разное", 1, "", "ic_hs" end
                if id == 77101 then return "Зеленый BoE шлем", bag4017[0][2], 2, 120, 68, "Доспехи", "Латы", 1, "INVTYPE_HEAD", "ic_h" end
                if id == 77102 then return "Синий BoE пояс", bag4017[0][3], 3, 150, 74, "Доспехи", "Латы", 1, "INVTYPE_WAIST", "ic_w" end
                return oGIIp and oGIIp(arg) or nil
            end
            _G.CustomAttuneItemStatus = function(eid)
                if eid == 77101 or eid == 77102 then return false, false, 0, true end
                return false, false, nil, false
            end
            local sentPut = {}
            _G.SendAddonMessage = function(p, m)
                if p == "ACMSG_IB_PUT" then sentPut[#sentPut + 1] = m end
            end

            ibPut.failUntil = {}
            ibPut.failStrikes = {}
            ibPut.inFlightKey = nil
            ibPut.manualPauseUntil = 0
            ibPut.fullUntil = 0
            ibPut.cooldownUntil = 0
            ibPut.lastTryAt = 0
            ibPut.minInterval = 0.26
            AP._lastAddonWhispAt = 0
            AP:SetSetting("ibAutoPutMode", "unabsorbed")
            AP:SetItemBankAutoPut(true)

            -- 40.17a: Green BoE (77101) & Blue BoE (77102) MUST both transfer even with boeAllowed=false & qualMask=16!
            _G._TIME = _G._TIME + 5.0
            local ok1, r1, c1 = AP:RunItemBankAutoPut(false)
            assert(ok1 == true and r1 == "put" and c1.eid == 77101 and sentPut[1] == "255:24",
                "40.17a1: Green BoE unabsorbed item must put even when AutoSwap boeAllowed=false & qualMask=16! got=" .. tostring(ok1) .. "," .. tostring(r1))
            assert(warmCalls == 0, "40.17b1: Hearthstone (name~=nil, equipLoc=='') MUST NOT trigger WarmItemCache! calls=" .. tostring(warmCalls))

            -- 40.17c: Safe 260ms server anti-flood spacing (rejects <0.26s, succeeds at >=0.28s) + shared AP._lastAddonWhispAt!
            bag4017[0][2] = nil
            _G._FireEvent("BAG_UPDATE", 0)
            assert(ibPut.inFlightKey == nil and (ibPut.scheduledAt - _G._TIME) <= 0.30,
                "40.17c1: Emptying in-flight bag slot must schedule next put cleanly within <=0.30s! got=" .. tostring((ibPut.scheduledAt or 0) - _G._TIME))
            _G._TIME = _G._TIME + 0.10
            local okEarly, rEarly = AP:RunItemBankAutoPut(false)
            assert(okEarly == false and rEarly == "rate_limit",
                "40.17c1b: Auto-Put MUST respect 260ms server whisper anti-flood limit (not fire at 0.10s)! got=" .. tostring(rEarly))
            _G._TIME = _G._TIME + 0.20
            local ok2, r2, c2 = AP:RunItemBankAutoPut(false)
            assert(ok2 == true and r2 == "put" and c2.eid == 77102 and sentPut[2] == "255:25",
                "40.17a2: Blue BoE item must transfer cleanly at 0.30s pacing! got=" .. tostring(ok2) .. "," .. tostring(r2))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tput", "WHISPER", UnitName("player"))
            bag4017[0][3] = nil

            -- 40.17b2: With only Hearthstone left, warmCalls remains 0 and no needsWarm retry scheduled
            _G._TIME = _G._TIME + 0.35
            ibPut.pending = false
            local ok3, r3 = AP:RunItemBankAutoPut(false)
            assert(ok3 == false and r3 == "no_candidates" and warmCalls == 0 and ibPut.pending == false,
                "40.17b2: Non-equip items must not trigger warm retries! r=" .. tostring(r3) .. " warm=" .. tostring(warmCalls))

            -- 40.17c2: AUCTION_HOUSE_CLOSED schedules fast safe resume (<= 0.35s) instead of waiting 1.5s!
            ibPut.pending = false
            _G._FireEvent("AUCTION_HOUSE_CLOSED")
            assert(ibPut.pending == true and (ibPut.scheduledAt - _G._TIME) <= 0.35,
                "40.17c2: AUCTION_HOUSE_CLOSED must schedule Auto-Put in <=0.35s! got=" .. tostring((ibPut.scheduledAt or 0) - _G._TIME))

            -- 40.17d: Valdris ASMSG_IB_RES 0\ttake must NOT trigger manualPauseUntil freeze!
            ibPut.manualPauseUntil = 0
            AP.serverSync.valdris.running = true
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\ttake", "WHISPER", UnitName("player"))
            assert((ibPut.manualPauseUntil or 0) == 0,
                "40.17d: Valdris take must NOT trigger manualPauseUntil freeze on Auto-Put!")
            AP.serverSync.valdris.running = false

            -- 40.17e: Adaptive throttle backoff survives 3 consecutive throttle responses with cooldownUntil & minInterval>=0.38s (NO 60s ban)
            ibPut.thrRetries = 0
            ibPut.minInterval = 0.26
            ibPut.cooldownUntil = 0
            for k = 1, 3 do
                ibPut.inFlightKey = "77101:0"
                ibPut.inFlightAt = _G._TIME
                AP.serverSync.onIBPutRes(2, "Слишком часто, подождите")
            end
            assert((ibPut.failUntil["77101:0"] or 0) == 0 and (ibPut.minInterval or 0) >= 0.38 and (ibPut.cooldownUntil or 0) > _G._TIME,
                "40.17e: 3 transient throttles must retry with adaptive minInterval>=0.38s & cooldownUntil (no 60s ban)!")

            -- 40.17f: Auction WAIT_HELLO auto-recovers by re-sending ACMSG_AH_OPEN after 1.2s if PrimeAH.serverOk stays nil
            local oPFh, oPAHh = _G.PrimeAuctionHouseFrame, _G.PrimeAH
            local sentAHRec = {}
            _G.SendAddonMessage = function(p, m)
                if type(p) == "string" and p:find("^ACMSG_AH_") then sentAHRec[#sentAHRec + 1] = { p = p, m = m } end
            end
            _G.PrimeAuctionHouseFrame = CreateFrame("Frame", "PrimeAHFrame_4017")
            _G.PrimeAuctionHouseFrame:Show()
            _G.PrimeAH = { frame = _G.PrimeAuctionHouseFrame, serverOk = nil, panels = {} }
            AP:StopAuctionEngine("reset", true)
            assert(AP:StartAuctionScan() == true and AP.aucEngine.state == "WAIT_HELLO",
                "40.17f1: StartAuctionScan with serverOk==nil must enter WAIT_HELLO")
            _G._TIME = _G._TIME + 1.5
            for _, fr in ipairs(_G._FRAMES or {}) do
                if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.2) end
            end
            assert(#sentAHRec >= 1 and sentAHRec[1].p == "ACMSG_AH_OPEN",
                "40.17f2: WAIT_HELLO must auto re-send ACMSG_AH_OPEN after 1.2s when PrimeAH.serverOk is nil!")
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_HELLO", "1\t7\t5\t15", "WHISPER", UnitName("player"))
            assert(_G.PrimeAH.serverOk == true, "40.17f3: ASMSG_AH_HELLO must sync PrimeAH.serverOk=true!")
            AP:StopAuctionEngine("cleanup", true)
            _G.PrimeAuctionHouseFrame:Hide()
            _G.PrimeAuctionHouseFrame, _G.PrimeAH = oPFh, oPAHh

            -- Cleanup 40.17
            AP:SetItemBankAutoPut(prevPutOn == true)
            AP:SetSetting("ibAutoPutMode", prevPutMode or "unabsorbed")
            ibPut.failUntil = {}
            ibPut.failStrikes = {}
            ibPut.inFlightKey = nil
            ibPut.thrRetries = 0
            ibPut.cooldownUntil = 0
            ibPut.minInterval = 0.26
            AP._lastAddonWhispAt = 0
            AP.GetAutoSwapSummary = oGAS
            AP.serverSync._ibWarmCache = oWarm
            _G.PRIME_ItemBank = oIB
            _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetItemInfo, _G.GetContainerItemInfo = oGNS, oGIL, oGIIp, oGInf
            _G.CustomAttuneItemStatus, _G.SendAddonMessage = oCAISp, oSAMp
        end

        -- 40.18: Staggered login sync & Paragon anti-flood protection (no 0ms ACMSG_PARAGON_DATA_REQUEST burst + quiet window + idle retry)
        do
            local oSD18, oPC18, oPF18, oSSM18, oSAM18 = _G.serverData, _G.ParagonCore, _G.ParagonFrame, _G.SendServerMessage, _G.SendAddonMessage
            local paraReqs = 0
            local sentSync = {}
            _G.serverData = {}
            _G.ParagonCore = {
                hasData = false,
                RequestData = function() paraReqs = paraReqs + 1 end,
            }
            local mockPF = CreateFrame("Frame", "ParagonFrame", UIParent)
            mockPF:Hide()
            _G.ParagonFrame = mockPF
            _G.SendServerMessage = function(p, b) table.insert(sentSync, tostring(p or "")) end
            _G.SendAddonMessage = function(p, b) table.insert(sentSync, tostring(p or "")) end

            _G._TIME = _G._TIME + 20
            local t0 = _G._TIME
            AP:RequestServerSync(false)
            -- Must send ONLY ACMSG_ATC_SUMMARY synchronously (NOT WH_SYNC, WB_CD, or ParagonCore.RequestData in same 0ms frame!)
            assert(#sentSync <= 1 and paraReqs == 0,
                "40.18a: RequestServerSync must NOT burst WH_SYNC/WB_CD/ParagonCore.RequestData in 0ms frame! sent=" .. tostring(#sentSync) .. " para=" .. tostring(paraReqs))

            -- Opening ParagonFrame must reserve a quiet window on AP._lastAddonWhispAt (>= now + 0.30s)
            mockPF:Show()
            assert((AP._lastAddonWhispAt or 0) >= t0 + 0.30,
                "40.18b: ParagonFrame OnShow must reserve >=0.30s quiet window on AP._lastAddonWhispAt!")

            -- Advance timers cleanly until staggered Paragon recovery fires when whisper channel is idle
            for _ = 1, 28 do
                _G._TickAll(0.25)
            end
            assert(paraReqs >= 1,
                "40.18c: Staggered Paragon safe sync must fire ParagonCore.RequestData once whisper channel is idle! para=" .. tostring(paraReqs))

            -- Once serverData arrives (level > 0), retries must stop and NOT spam ParagonCore.RequestData
            _G.serverData = { level = 455, expMax = 1158650 }
            _G.ParagonCore.hasData = true
            local afterDataReqs = paraReqs
            for _ = 1, 20 do
                _G._TickAll(0.3)
            end
            assert(paraReqs == afterDataReqs,
                "40.18d: Once Paragon data arrives, safe retry must stop immediately! before=" .. tostring(afterDataReqs) .. " after=" .. tostring(paraReqs))

            mockPF:Hide()
            _G.serverData, _G.ParagonCore, _G.ParagonFrame, _G.SendServerMessage, _G.SendAddonMessage = oSD18, oPC18, oPF18, oSSM18, oSAM18
        end

        -- 40.19: BuildAuctionCandidate safely guards nil ParseItemRecord(eid)
        do
            local origPIR, origCan, origGet = AP.ParseItemRecord, AP.CanHeroAbsorb, AP.GetItemInfo
            local origGI = _G.GetItemInfo
            AP.ParseItemRecord = function() return nil end
            AP.CanHeroAbsorb = function() return true end
            AP.GetItemInfo = function()
                return { itemId = 999419, name = "Тест Лот", quality = 3, ilvl = 200, doneTier = -1, isNew = true, isCompleted = false, coreStatsSum = 50, newBasePct = 20, immediateNewStats = 10 }
            end
            _G.GetItemInfo = function() return nil end
            local okB, cand = pcall(function() return AP:BuildAuctionCandidate(999419, 0, 10000, 1, false, "Тест Лот", 3) end)
            AP.ParseItemRecord, AP.CanHeroAbsorb, AP.GetItemInfo, _G.GetItemInfo = origPIR, origCan, origGet, origGI
            assert(okB and cand and cand.uncachedMeta == true,
                "40.19: BuildAuctionCandidate must not crash when ParseItemRecord returns nil! ok=" .. tostring(okB))
        end
    end
    ''')

    if include_talorian:
        lua.execute(r'''
        local AP = AttuneParser
        local TTP = TalorianTP
        _G._FireEvent("ADDON_LOADED", "TalorianTP")
        _G._FireEvent("PLAYER_LOGIN")

        -- 40.7a: TalorianTP_Skin StyleInput / WireEditBox / AttachScroll delta==0
        do
            local PS = TTP.Skin
            local w = CreateFrame("Frame", nil, UIParent)
            PS.StyleInput(w)
            local bg1 = w._psInBg
            PS.StyleInput(w)
            assert(w._psInBg == bg1, "40.7a1: TalorianTP_Skin StyleInput must not duplicate _psInBg!")
            local h = CreateFrame("Frame", nil, UIParent)
            h:SetSize(180, 100)
            local sf2 = PS.AttachScroll(h, 100, 20, 5, function() end)
            sf2:SetTotal(15)
            sf2.offset = 3
            sf2._scripts.OnMouseWheel(sf2, 0)
            assert(sf2.offset == 3, "40.7a2: TalorianTP_Skin AttachScroll delta==0 must not scroll! got=" .. tostring(sf2.offset))
        end

        -- 40.7b: TalorianTP macro commands & card mBtn call mainUI:RefreshButtons() cleanly (no self==nil crash!)
        do
            local oICL, oGNM, oGMI, oCM, oEM, oDM = _G.InCombatLockdown, _G.GetNumMacros, _G.GetMacroInfo, _G.CreateMacro, _G.EditMacro, _G.DeleteMacro
            local macros = {}
            _G.InCombatLockdown = function() return false end
            _G.GetNumMacros = function() return 0, #macros end
            _G.GetMacroInfo = function(idx)
                local m = macros[idx - 36]
                if m then return m.name, m.icon, m.body end
            end
            _G.CreateMacro = function(name, icon, body)
                macros[#macros + 1] = { name = name, icon = icon, body = body }
                return 36 + #macros
            end
            _G.EditMacro = function(idx, name, icon, body)
                local m = macros[idx - 36]
                if m then m.name, m.icon, m.body = name, icon, body end
                return idx
            end
            _G.DeleteMacro = function(idx) table.remove(macros, idx - 36) end

            TTP:OpenUI(1)
            local ui = _G.TalorianMainFrame
            assert(ui and ui.destButtons and ui.destButtons[1] and ui.destButtons[1].mBtn, "40.7b0: TalorianMainFrame must open on tab 1")
            TalorianTP_CreateMacro_TopRaids()
            TalorianTP_CreateMacro_Buffer()
            TalorianTP_Delete_TopRaids()
            if ui.destButtons[1].destData and ui.destButtons[1].mBtn._scripts and ui.destButtons[1].mBtn._scripts.OnClick then
                ui.destButtons[1].mBtn._scripts.OnClick(ui.destButtons[1].mBtn, "LeftButton")
            end
            _G.InCombatLockdown, _G.GetNumMacros, _G.GetMacroInfo, _G.CreateMacro, _G.EditMacro, _G.DeleteMacro = oICL, oGNM, oGMI, oCM, oEM, oDM
        end

        -- 40.7c: UpdateSecureBtnMacro does not emit /cast when player does not own Talorian, and throttles <1.2s double-click
        do
            local oGNC, oGCI = _G.GetNumCompanions, _G.GetCompanionInfo
            local b = CreateFrame("Button", nil, UIParent, "SecureActionButtonTemplate")
            TalorianTP_DB.enabled = true
            -- Case 1: does not own Talorian
            _G.GetNumCompanions = function() return 0 end
            if TTP._comp then TTP._comp.critterCache = nil end
            if TTP.serverCtrl and TTP.serverCtrl.ret then TTP.serverCtrl.ret.loaded = false end
            _G.TalorianTP_UpdateSecureMacro(b)
            local mtNoOwn = b:GetAttribute("macrotext") or ""
            assert(not mtNoOwn:find("/cast", 1, true),
                "40.7c1: UpdateSecureBtnMacro must not emit /cast when player does not own Talorian! got=" .. mtNoOwn)

            -- Case 2: owns Talorian, not summoned -> first call emits /cast, immediate second call (<1.2s) must NOT double-cast
            _G.GetNumCompanions = function() return 1 end
            _G.GetCompanionInfo = function(_, i) if i == 1 then return 1, "Талориан", 91200, "icon", false end end
            if TTP._comp then TTP._comp.critterCache = nil end
            _G._TIME = _G._TIME + 10
            _G.TalorianTP_UpdateSecureMacro(b)
            local mtFirst = b:GetAttribute("macrotext") or ""
            assert(mtFirst:find("/cast", 1, true), "40.7c2: First call with owned unsummoned Talorian must emit /cast!")
            _G._TIME = _G._TIME + 0.3
            _G.TalorianTP_UpdateSecureMacro(b)
            local mtSecond = b:GetAttribute("macrotext") or ""
            assert(not mtSecond:find("/cast", 1, true),
                "40.7c3: Immediate second call (<1.2s) must throttle /cast to prevent toggle-dismiss! got=" .. mtSecond)
            _G.GetNumCompanions, _G.GetCompanionInfo = oGNC, oGCI
        end

        -- 40.7d: AttuneParser handles FORGE_VIEW_UPDATED('TRADE') and TalorianTP delegates shared helpers to AP
        do
            assert(TTP.Skin == AP.Skin, "40.7d0: TalorianTP.Skin must alias AttuneParser.Skin!")
            assert(TTP.IsCombatLocked == AP.IsCombatLocked and TTP.HasBitMask == AP.HasBitMask,
                "40.7d0b: TalorianTP core helpers must delegate to AttuneParser!")
            local prevTF = _G.TradeFrame
            local prevGetCands = AP.GetInspectTradeCandidates
            local prevAddMsg = DEFAULT_CHAT_FRAME.AddMessage
            local msgs = {}
            _G.TradeFrame = { IsShown = function() return true end }
            AP.GetInspectTradeCandidates = function(_, ctx)
                if ctx == "TRADE" then
                    return { { itemId = 40384, name = "ТестТопор", quality = 4, canGainNow = true, isNew = true, gainNowPct = 20, gainNowStats = 55 } }
                end
                return {}
            end
            DEFAULT_CHAT_FRAME.AddMessage = function(self, msg)
                msgs[#msgs + 1] = tostring(msg or "")
            end
            AP:Fire("FORGE_VIEW_UPDATED", "TRADE")
            _G.TradeFrame = prevTF
            AP.GetInspectTradeCandidates = prevGetCands
            DEFAULT_CHAT_FRAME.AddMessage = prevAddMsg
            local foundTradeMsg = false
            for _, m in ipairs(msgs) do
                if m:find("Полезно к поглощению", 1, true) then foundTradeMsg = true; break end
            end
            assert(foundTradeMsg,
                "40.7d: AttuneParser FORGE_VIEW_UPDATED('TRADE') must report trade candidates!")
        end

        -- 40.8b (Post-cleanliness): TalorianTP.IsCombatLocked() flushes deferred UI on PLAYER_REGEN_ENABLED even if UnitAffectingCombat lags 1 frame + ToggleEnabled()
        do
            assert(type(TTP.Skin.BD_SOLID_1) == "table" and type(TTP.Skin.BD_FILL) == "table" and type(TTP.Skin.BD_EDGE_1) == "table",
                "40.8b1: TalorianTP.Skin must export reusable BD_SOLID_1/BD_FILL/BD_EDGE_1 constants!")
            local oICL, oUAC = _G.InCombatLockdown, _G.UnitAffectingCombat
            _G.InCombatLockdown = function() return false end
            _G.UnitAffectingCombat = function() return true end
            assert(TTP.IsCombatLocked() == false and TTP.IsInCombat() == true,
                "40.8b2: TalorianTP IsCombatLocked vs IsInCombat must distinguish InCombatLockdown from UnitAffectingCombat!")
            TTP._pendingLayoutRefresh = true
            _G._FireEvent("PLAYER_REGEN_ENABLED")
            assert(TTP._pendingLayoutRefresh == nil,
                "40.8b3: PLAYER_REGEN_ENABLED must flush _pendingLayoutRefresh even while UnitAffectingCombat lags 1 frame!")
            _G.InCombatLockdown, _G.UnitAffectingCombat = oICL, oUAC

            local prevEn = TalorianTP_DB.enabled
            TTP:ToggleEnabled()
            assert(TalorianTP_DB.enabled == (not prevEn), "40.8b4: TalorianTP:ToggleEnabled() must toggle enabled state!")
            TTP:ToggleEnabled()
            assert(TalorianTP_DB.enabled == prevEn, "40.8b5: Second TalorianTP:ToggleEnabled() must restore enabled state!")
        end

        -- 40.9b (Option 2 deep refactor): TalorianTP MakeText/Print + modularized InitTalorianUI tabs 1..5 & highlights
        do
            local tmpF = CreateFrame("Frame", nil, UIParent)
            assert(TTP.Skin.MakeText(tmpF, "B", 11.5) ~= nil, "40.9b1: TalorianTP.Skin.MakeText must return FontString")
            local captured = {}
            local origAM = DEFAULT_CHAT_FRAME.AddMessage
            DEFAULT_CHAT_FRAME.AddMessage = function(_, m) captured[#captured + 1] = tostring(m or "") end
            TTP.Print("ttp_opt2_ok")
            DEFAULT_CHAT_FRAME.AddMessage = origAM
            assert(#captured == 1 and captured[1]:find("[Talorian]", 1, true) and captured[1]:find("ttp_opt2_ok", 1, true),
                "40.9b2: TalorianTP.Print must route dynamically through DEFAULT_CHAT_FRAME:AddMessage with prefix!")

            TTP:OpenUI(1)
            local ui = _G.TalorianMainFrame
            assert(ui and ui.modeBtns and #ui.modeBtns == 5 and ui.raidDiffBtns and #ui.raidDiffBtns == 4 and ui.dungeonDiffBtns and #ui.dungeonDiffBtns == 2,
                "40.9b3: Modularized InitTalorianUI must create all mode/diff buttons")
            for tabId = 1, 5 do
                TalorianTP_DB.activeTab = tabId
                ui:SwitchTab(tabId)
            end
            TalorianTP_DB.activeTab = 1
            ui:ApplyBlockLayout()
            ui:UpdateModeHighlight()
            ui:UpdateRaidEraHighlight()
            ui:UpdateDungeonEraHighlight()
            ui:UpdateStatusNote()
            ui:UpdateDiffButtonCounts()
        end

        -- 40.16d: Integrated TalorianTP 'Вещи по рейдам и подземельям' (ICC) excludes DK Sigils for DRUID and Warrior T10 for PALADIN
        do
            local oUC, oGII, oCAIS = _G.UnitClass, _G.GetItemInfo, _G.CustomAttuneItemStatus
            local curCls = "DRUID"
            _G.UnitClass = function() return curCls, curCls end
            _G.GetItemInfo = function(arg)
                local id = AP.ExtractItemId(arg)
                if id == 51219 then
                    return "Освященная кираса имирьярского повелителя", "|cffa335ee|Hitem:51219:0:0:0:0:0:0:0:80|h[Освященная кираса имирьярского повелителя]|h|r", 4, 264, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "Interface\\Icons\\INV_Chest_Plate_26"
                end
                return oGII(arg)
            end
            _G.CustomAttuneItemStatus = function(eid)
                if eid == 51219 and curCls ~= "WARRIOR" then return 0, true, 0, true end
                return oCAIS and oCAIS(eid) or 0, false, 0, true
            end
            AP:InvalidateCaches(false)
            AP:OpenInstanceItems(4812)
            local af = _G.TalorianAnalysisFrame
            assert(af and af:IsShown(), "40.16d1: TalorianAnalysisFrame must open for ICC (4812)")
            for _, row in ipairs(af.itemRows or {}) do
                if row:IsShown() and row.itemData then
                    assert(row.itemData.id ~= 50459 and row.itemData.id ~= 50462,
                        "40.16d2: Talorian ICC Explorer for DRUID must NOT show DK Sigil #" .. tostring(row.itemData.id))
                end
            end
            curCls = "PALADIN"
            AP:InvalidateCaches(false)
            AP:OpenInstanceItems(4812)
            for _, row in ipairs(af.itemRows or {}) do
                if row:IsShown() and row.itemData then
                    assert(row.itemData.id ~= 50459 and row.itemData.id ~= 50462 and row.itemData.id ~= 51219,
                        "40.16d3: Talorian ICC Explorer for PALADIN must NOT show DK Sigils or Warrior T10 51219! got=" .. tostring(row.itemData.id))
                end
            end
            af:Hide()
            _G.UnitClass, _G.GetItemInfo, _G.CustomAttuneItemStatus = oUC, oGII, oCAIS
            AP:InvalidateCaches(false)
        end

        -- 40.18b: TalorianTP SC:RequestAllStates paces login queries (zero 0ms 6-whisper burst!)
        do
            local oSSM18b, oSAM18b = _G.SendServerMessage, _G.SendAddonMessage
            local burstT = {}
            _G.SendServerMessage = function(p) table.insert(burstT, tostring(p or "")) end
            _G.SendAddonMessage = function(p) table.insert(burstT, tostring(p or "")) end
            _G._TIME = _G._TIME + 10
            assert(TTP.serverCtrl and type(TTP.serverCtrl.RequestAllStates) == "function", "40.18b0: RequestAllStates must exist")
            TTP.serverCtrl:RequestAllStates(true)
            assert(#burstT == 0,
                "40.18b1: TalorianTP SC:RequestAllStates must pace queries via queueDriver (0 synchronous burst)! got=" .. tostring(#burstT))
            _G.SendServerMessage, _G.SendAddonMessage = oSSM18b, oSAM18b
        end

        -- 40.20: TalorianTP GetZoneAnalysisCached epoch invalidation, SavedVariables snapshot hydration, and ACMSG_PRIMERET dedup
        do
            _G._TIME = _G._TIME + 10
            local destICC = { name = "Цитадель Ледяной Короны", short = "ЦЛК", isRaid = true, exp = "WotLK", attune = 4812 }
            local prevLoaded = AP.serverAttuneLoaded
            local prevAbsSet = _G.CustomAttuneAbsorbedSet
            local prevSrvZ = AP.serverZoneItems
            _G.TalorianTP_DB = _G.TalorianTP_DB or {}
            _G.TalorianTP_DB.zoneCache = {}
            AP.serverAttuneLoaded = true
            local zaLive = TTP.GetZoneAnalysisCached(destICC, 4, AP, nil, true)
            assert(zaLive and zaLive.totalPool and zaLive.totalPool > 0, "40.20a: Live GetZoneAnalysisCached must return pool for ICC")
            assert(type(_G.TalorianTP_DB.zoneCache) == "table" and next(_G.TalorianTP_DB.zoneCache) ~= nil,
                "40.20b: Live GetZoneAnalysisCached must save compact snapshot to TalorianTP_DB.zoneCache")

            -- Bump AP zoneEpoch & confirm cache recomputes; then simulate pre-sync /reload hydration
            local zaAgain = TTP.GetZoneAnalysisCached(destICC, 4, AP, nil, true)
            assert(zaAgain == zaLive, "40.20c: Repeated GetZoneAnalysisCached within same AP._zoneEpoch must hit RAM cache cleanly")
            AP.serverAttuneLoaded = false
            _G.CustomAttuneAbsorbedSet = nil
            AP.serverZoneItems = {}
            AP:InvalidateZoneCache(nil)
            local zaHyd = TTP.GetZoneAnalysisCached(destICC, 4, AP, nil, true)
            assert(zaHyd and zaHyd._fromSnapshot == true and zaHyd.totalPool == zaLive.totalPool,
                "40.20d: Before server sync completes, GetZoneAnalysisCached must hydrate persisted TalorianTP_DB.zoneCache snapshot!")
            AP.serverAttuneLoaded = prevLoaded
            _G.CustomAttuneAbsorbedSet = prevAbsSet
            AP.serverZoneItems = prevSrvZ
            AP:InvalidateZoneCache(nil)

            -- ACMSG_PRIMERET dedup: fresh ASMSG_PRIMERET skips redundant ACMSG_PRIMERET get in RequestAllStates(false)
            local oSAM20 = _G.SendAddonMessage
            local sentRet = 0
            _G.SendAddonMessage = function(p, b)
                if p == "ACMSG_PRIMERET" and b == "get" then sentRet = sentRet + 1 end
            end
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_PRIMERET", "1\t2\t0\t3\t1\t1\t1\t1\t1\t1\t1", "UNKNOWN", UnitName("player"))
            _G._TIME = _G._TIME + 3.0
            TTP.serverCtrl._lastReqAllAt = 0
            TTP.serverCtrl:RequestAllStates(false)
            _G._TickAll(0.45)
            _G._TickAll(0.45)
            assert(sentRet == 0, "40.20e: RequestAllStates(false) must skip duplicate ACMSG_PRIMERET get right after fresh ASMSG_PRIMERET! got=" .. tostring(sentRet))
            _G.SendAddonMessage = oSAM20
        end
        ''')

    # 40.21: ItemBank Auto-Put keeps all absorbed non-set items (even T3 / stale forgeBag / uncached), deposits Mor'Kel & custom non-DE set items
    lua.execute(r'''
    do
        local AP = _G.AttuneParser
        local prevPutMode = AP:GetSetting("ibAutoPutMode")
        local oCAIS = _G.CustomAttuneItemStatus
        local oGII = _G.GetItemInfo
        local oGCNS = _G.GetContainerNumSlots
        local oGCIL = _G.GetContainerItemLink
        local oGCII = _G.GetContainerItemInfo
        local oAbsSet = _G.CustomAttuneAbsorbedSet

        _G.CustomAttuneAbsorbedSet = { [77101] = true, [77102] = true, [47748] = true, [77103] = true }
        AP.serverAttuneLoaded = true
        local mockMeta = {
            [77101] = { "Погл. Т3 плечи", 4, 264, "INVTYPE_SHOULDER", "Interface\\Icons\\INV_Shoulder_01" },
            [77102] = { "Погл. старый слот", 4, 245, "INVTYPE_WAIST", "Interface\\Icons\\INV_Belt_01" },
            [47748] = { "Капюшон завоеваний Кадгара", 4, 232, "INVTYPE_HEAD", "Interface\\Icons\\INV_Helmet_01" },
            [77103] = { "Кастом сет нераспыл", 4, 251, "INVTYPE_CHEST", "Interface\\Icons\\INV_Chest_01" },
        }
        _G.GetItemInfo = function(arg)
            local eid = tonumber(type(arg) == "string" and arg:match("item:(%d+)") or arg)
            local m = eid and mockMeta[eid]
            if m then
                return m[1], "|cffa335ee|Hitem:" .. eid .. ":0:0:0:0:0:0:0:80|h[" .. m[1] .. "]|h|r", m[2], m[3], 80, "Броня", "Ткань", 1, m[4], m[5]
            end
            return oGII(arg)
        end
        _G.CustomAttuneItemStatus = function(eid, forge, sfx)
            if eid == 77101 then return true, false, 0, true end
            if eid == 77102 then return (tonumber(forge or 0) == 0), false, 0, true end
            if eid == 47748 then return true, false, 0, true end
            if eid == 77103 then return true, false, 0, true end
            return oCAIS(eid, forge, sfx)
        end

        -- Stale forge tier 3 left at bag=0 slot=2 from previous item 99999 must NOT mark 77102 (tier 0) as unabsorbed!
        AP.forgeBag = { [0] = { [1] = 3, [2] = 3, [3] = 0, [4] = 0 } }
        AP.forgeBagEid = { [0] = { [1] = 77101, [2] = 99999, [3] = 47748, [4] = 77103 } }
        local bag = { [0] = {
            [1] = "item:77101:0:0:0:0:0:0",
            [2] = "item:77102:0:0:0:0:0:0",
            [3] = "item:47748:0:0:0:0:0:0",
            [4] = "item:77103:0:0:0:0:0:0",
        } }
        _G.GetContainerNumSlots = function(b) return (b == 0) and 4 or 0 end
        _G.GetContainerItemLink = function(b, s) return bag[b] and bag[b][s] end
        _G.GetContainerItemInfo = function() return nil, 1, false end

        -- Ensure scanTip reports non-disenchantable set lines for 77103
        local st = _G.AP_IBAutoScanTip or CreateFrame("GameTooltip", "AP_IBAutoScanTip", UIParent, "GameTooltipTemplate")
        local oSbi, oNl = st.SetBagItem, st.NumLines
        local oL1, oL2, oL3 = _G.AP_IBAutoScanTipTextLeft1, _G.AP_IBAutoScanTipTextLeft2, _G.AP_IBAutoScanTipTextLeft3
        local L1 = oL1 or st:CreateFontString()
        local L2 = oL2 or st:CreateFontString()
        local L3 = oL3 or st:CreateFontString()
        _G.AP_IBAutoScanTipTextLeft1, _G.AP_IBAutoScanTipTextLeft2, _G.AP_IBAutoScanTipTextLeft3 = L1, L2, L3
        st.SetBagItem = function(self, b, s)
            local lk = bag[b] and bag[b][s]
            local eid = lk and tonumber(lk:match("item:(%d+)"))
            if eid == 77103 then
                L1:SetText("Кастом сет нераспыл")
                L2:SetText("Распыление невозможно")
                L3:SetText("Тестовый комплект (1/5)")
            else
                L1:SetText("Обычная вещь")
                L2:SetText("Персональный при получении")
                L3:SetText("Уровень предмета 245")
            end
            return true
        end
        st.NumLines = function() return 3 end

        for _, mode in ipairs({ "unabsorbed", "unabsorbed_other", "all_except_upgrade" }) do
            AP:SetSetting("ibAutoPutMode", mode)
            local ps = AP:GetItemBankPutSummary(true)
            assert(ps.eligibleCount == 2 and ps.keptUpgrade == 2,
                "40.21a (" .. mode .. "): must keep 77101+77102 in bags and mark 47748+77103 for ItemBank! got elig=" .. tostring(ps.eligibleCount) .. " kept=" .. tostring(ps.keptUpgrade))
        end

        st.SetBagItem, st.NumLines = oSbi, oNl
        _G.AP_IBAutoScanTipTextLeft1, _G.AP_IBAutoScanTipTextLeft2, _G.AP_IBAutoScanTipTextLeft3 = oL1, oL2, oL3
        AP:SetSetting("ibAutoPutMode", prevPutMode or "unabsorbed")
        _G.CustomAttuneItemStatus = oCAIS
        _G.GetItemInfo = oGII
        _G.GetContainerNumSlots = oGCNS
        _G.GetContainerItemLink = oGCIL
        _G.GetContainerItemInfo = oGCII
        _G.CustomAttuneAbsorbedSet = oAbsSet
    end

    -- 40.22: Unified server pacing & anti-flood deduplication (AP.QueueServerRequest + non-redundant RequestServerSync(false))
    do
        local AP = _G.AttuneParser
        local oSSM22, oSAM22 = _G.SendServerMessage, _G.SendAddonMessage
        local sent22 = {}
        _G.SendServerMessage = function(p, b) sent22[#sent22 + 1] = tostring(p or "") end
        _G.SendAddonMessage = function(p, b) sent22[#sent22 + 1] = tostring(p or "") end

        AP.serverZonesLoaded = true
        AP.forgeMapLoaded = true
        AP.serverMilestones = AP.serverMilestones or {}
        AP.serverMilestones.loaded = true
        AP.serverSync.wh.loaded = true
        AP.serverSync.wb.loaded = true
        for _ = 1, 20 do _G._TickAll(0.60) end
        sent22 = {}

        AP:QueueServerRequest("ACMSG_FORGE_SYNC")
        AP:QueueServerRequest("ACMSG_FORGE_SYNC")
        assert(#sent22 == 0, "40.22a: QueueServerRequest must not burst synchronously! got=" .. tostring(#sent22))
        _G._TickAll(0.55)
        assert(#sent22 == 1 and sent22[1] == "ACMSG_FORGE_SYNC",
            "40.22b: QueueServerRequest must dedup identical queued requests into 1 paced send! got=" .. tostring(#sent22))

        -- Non-forced RequestWhereItemsSync must respect 15s cooldown & enqueue cleanly
        sent22 = {}
        AP.serverSync.wh.lastReqAt = 0
        AP._lastAddonWhispAt = _G._TIME
        AP:RequestWhereItemsSync(false)
        assert(AP:RequestWhereItemsSync(false) == false, "40.22c: Immediate repeat RequestWhereItemsSync(false) must throttle!")
        _G._TickAll(0.55)
        assert(#sent22 == 1 and sent22[1] == "ACMSG_WH_SYNC",
            "40.22d: RequestWhereItemsSync must dispatch safely through QueueServerRequest! got=" .. tostring(#sent22))

        _G.SendServerMessage, _G.SendAddonMessage = oSSM22, oSAM22
    end

    -- 40.23: PrimeCacheWarmer.Running() yields background scan & QUEST_QUERY_COMPLETE deduplicates QueryQuestsCompleted
    do
        local AP = _G.AttuneParser
        local oPCW = _G.PrimeCacheWarmer
        local oQQC = _G.QueryQuestsCompleted
        _G.PrimeCacheWarmer = {
            StoreBusy = function() return false end,
            Running = function() return true end,
        }
        assert(AP:IsStoreCacheBusy() == true, "40.23a: IsStoreCacheBusy must yield while PrimeCacheWarmer.Running() is true!")
        _G.PrimeCacheWarmer = {
            StoreBusy = function() return false end,
            Running = function() return false end,
        }
        assert(AP:IsStoreCacheBusy() == false, "40.23b: IsStoreCacheBusy must return false once PrimeCacheWarmer finishes!")

        local qqcCount = 0
        _G.QueryQuestsCompleted = function() qqcCount = qqcCount + 1 end
        _G._FireEvent("QUEST_QUERY_COMPLETE")
        _G._FireEvent("PLAYER_ENTERING_WORLD")
        for _ = 1, 14 do _G._TickAll(0.5) end
        assert(qqcCount == 0, "40.23c: AttuneParser must NOT duplicate QueryQuestsCompleted once QUEST_QUERY_COMPLETE arrived! got=" .. tostring(qqcCount))

        _G.PrimeCacheWarmer = oPCW
        _G.QueryQuestsCompleted = oQQC
    end

    -- 40.24: Guard against InCombatLockdown EquipCursorItem() taint loops & stuck-cursor abort
    do
        local AP = _G.AttuneParser
        local oPCI, oCHI, oECI, oCC = _G.PickupContainerItem, _G.CursorHasItem, _G.EquipCursorItem, _G.ClearCursor
        local oGCNS, oGCIL, oGCII, oICL = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo, _G.InCombatLockdown
        local eciCalls = 0
        local cursorStuck = false
        local stickOnEquip = false
        _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
        _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "item:60021:0:0:0:0:0:0" or nil end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        _G.PickupContainerItem = function() cursorStuck = true end
        _G.CursorHasItem = function() return cursorStuck end
        _G.EquipCursorItem = function()
            eciCalls = eciCalls + 1
            cursorStuck = stickOnEquip
        end
        _G.ClearCursor = function() cursorStuck = false end
        _G.InCombatLockdown = function() return true end

        AP.serverSync.ib.items = {}
        AP.serverSync.ib.loaded = true
        AP:SetSetting("ibAutoEquip", true)
        AP:SetSetting("ibEquipInCombat", true)
        AP:SetSetting("ibEquipFromBags", true)
        local okComb, rComb = AP:RunItemBankAutoEquip(false)
        assert(okComb == false and (rComb == "combat" or rComb == "ib_empty") and eciCalls == 0,
            "40.24a: InCombatLockdown must never call EquipCursorItem! got calls=" .. tostring(eciCalls) .. " r=" .. tostring(rComb))

        -- Out of combat: if EquipCursorItem fails to clear cursor (stays stuck), return false and mark bagFailUntil instead of looping 400x
        _G.InCombatLockdown = function() return false end
        stickOnEquip = true
        local okStuck = AP:RunItemBankAutoEquip(true)
        assert(okStuck == false and eciCalls == 1,
            "40.24b: Stuck cursor after EquipCursorItem must abort cleanly and return false! got ok=" .. tostring(okStuck) .. " calls=" .. tostring(eciCalls))

        AP:SetSetting("ibAutoEquip", false)
        _G.PickupContainerItem, _G.CursorHasItem, _G.EquipCursorItem, _G.ClearCursor = oPCI, oCHI, oECI, oCC
        _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo, _G.InCombatLockdown = oGCNS, oGCIL, oGCII, oICL
    end

    -- 40.25: ItemBank Auto-Put blocks duplicates (in IB, in bags, recentPutKeys, unenriched wh.ibg) and stale-doneTier>=bagForge items
    do
        local AP = _G.AttuneParser
        local prevPutMode = AP:GetSetting("ibAutoPutMode")
        local oCAIS, oGII, oGCNS, oGCIL, oGCII = _G.CustomAttuneItemStatus, _G.GetItemInfo, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo
        local oCAP, oPIB = _G.CustomAttuneProgress, _G.PRIME_ItemBank

        local mockMeta = {
            [77201] = { "Блеклая коса", 4, 245, "INVTYPE_2HWEAPON", "Interface\\Icons\\INV_Staff_01" },
            [77202] = { "Дубль кольцо", 4, 245, "INVTYPE_FINGER", "Interface\\Icons\\INV_Ring_01" },
            [77203] = { "Погл. эпик (doneTier=2)", 4, 251, "INVTYPE_WAIST", "Interface\\Icons\\INV_Belt_01" },
        }
        _G.GetItemInfo = function(arg)
            local eid = tonumber(type(arg) == "string" and arg:match("item:(%d+)") or arg)
            local sfx = tonumber(type(arg) == "string" and arg:match("item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:([^:]+)") or 0) or 0
            local m = eid and mockMeta[eid]
            if m then
                local nm = m[1] .. (sfx ~= 0 and (" sfx" .. sfx) or "")
                return nm, "|cffa335ee|Hitem:" .. eid .. ":0:0:0:0:0:" .. sfx .. ":0:80|h[" .. nm .. "]|h|r", m[2], m[3], 80, "Доспехи", "Латы", 1, m[4], m[5]
            end
            return oGII(arg)
        end
        _G.CustomAttuneItemStatus = function(eid, forge, sfx)
            if eid == 77201 or eid == 77202 or eid == 77203 then
                return false, false, 0, true
            end
            return oCAIS(eid, forge, sfx)
        end
        _G.CustomAttuneProgress = function(eid, sfx)
            if eid == 77203 then return 2, 0, 0, 100 end -- Epic/Legendary already absorbed even if CustomAttuneItemStatus returned false!
            return -1, 0, 0, 0
        end

        AP.forgeBag = { [0] = { [5] = 1, [6] = 3 } }
        AP.forgeBagEid = { [0] = { [5] = 77203, [6] = 77299 } }
        AP.serverSync.ibPut.recentPutKeys = {}
        AP.serverSync.wh.ibg = {}
        AP.serverSync.wh.loaded = true
        -- ItemBank already has (77201, suffix=-42)
        _G.PRIME_ItemBank = {
            cap = 200,
            items = { { guid = 9901, entry = 77201, suffix = -42, forge = 2, link = "item:77201:0:0:0:0:0:-42:0:80" } },
        }
        local bag = { [0] = {
            [1] = "item:77201:0:0:0:0:0:-42:0:80", -- exact duplicate of item already in IB -> MUST SKIP!
            [2] = "item:77201:0:0:0:0:0:-99:0:80", -- different suffix copy #1 -> ELIGIBLE ONCE!
            [3] = "item:77201:0:0:0:0:0:-99:0:80", -- duplicate of same suffix in bag -> MUST SKIP!
            [4] = "item:77202:0:0:0:0:0:0:0:80",   -- unabsorbed ring #1 -> ELIGIBLE ONCE!
            [5] = "item:77203:0:0:0:0:0:0:0:80",   -- forge=1 while doneTier=2 -> absorbed/forge-ready MUST STAY IN BAG!
        } }
        _G.GetContainerNumSlots = function(b) return (b == 0) and 6 or 0 end
        _G.GetContainerItemLink = function(b, s) return bag[b] and bag[b][s] end
        _G.GetContainerItemInfo = function() return nil, 1, false end

        AP:SetSetting("ibAutoPutMode", "unabsorbed")
        local ps = AP:GetItemBankPutSummary(true)
        assert(ps.eligibleCount == 2 and ps.keptDup == 2 and ps.keptUpgrade == 1,
            "40.25a: Must allow 1 suffix(-99) + 1 ring(77202), keep 2 dups + 1 doneTier>=forge item! got elig=" .. tostring(ps.eligibleCount) .. " dup=" .. tostring(ps.keptDup) .. " upg=" .. tostring(ps.keptUpgrade))

        -- Deposit copy #1 of 77202 -> ACK sets recentPutKeys -> copy #2 in bag must NOT deposit before IB sync catches up!
        bag[0] = {
            [1] = "item:77202:0:0:0:0:0:0:0:80",
            [2] = "item:77202:0:0:0:0:0:0:0:80",
        }
        _G._SENT_ADDON = {}
        local okPut1, _, cPut1 = AP:RunItemBankAutoPut(true)
        assert(okPut1 == true and cPut1 and cPut1.eid == 77202, "40.25b: First copy of 77202 should deposit!")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_RES", "0\tput", "WHISPER", "TestHero")
        bag[0][1] = nil
        _G._TIME = _G._TIME + 1.0
        local okPut2, rPut2 = AP:RunItemBankAutoPut(true)
        assert(okPut2 == false and rPut2 and rPut2:find("дубли: 1", 1, true),
            "40.25c: Second copy of 77202 must be blocked by recentPutKeys before ASMSG_IB_ADD! got ok=" .. tostring(okPut2) .. " r=" .. tostring(rPut2))

        -- Also check onIBBagUpdate clears empty slot's stale forgeBag tier (bag=0 slot=6 was nil link)
        AP.serverSync.onIBBagUpdate()
        assert(AP.forgeBag[0][6] == nil and AP.forgeBagEid[0][6] == nil,
            "40.25d: onIBBagUpdate must clear stale forgeBag/forgeBagEid on empty slots!")

        AP:SetSetting("ibAutoPutMode", prevPutMode or "unabsorbed")
        _G.CustomAttuneItemStatus, _G.GetItemInfo, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo = oCAIS, oGII, oGCNS, oGCIL, oGCII
        _G.CustomAttuneProgress, _G.PRIME_ItemBank = oCAP, oPIB
    end

    -- 40.26: Auction per-lot boughtLotIds isolation + BLIZZ_BUY CHAT_MSG_SYSTEM rejection rollback
    do
        local AP = _G.AttuneParser
        local eng = AP.aucEngine
        local cand1 = { itemId = 77301, dedupKey = "77301:0", isNew = true, lotTier = 0, gainNowStats = 10, buyout = 10000, primeLot = { id = 5001 } }
        local cand2 = { itemId = 77301, dedupKey = "77301:0", isNew = true, lotTier = 0, gainNowStats = 10, buyout = 12000, primeLot = { id = 5002 } }
        eng.boughtLotIds = { [5001] = true }
        eng.sessionBought = {}
        local opts = { maxPriceCopper = 0, maxPerStatCopper = 0, reserveCopper = 0, buyNew = true, sessionBought = eng.sessionBought, boughtLotIds = eng.boughtLotIds }
        local ok1, c1 = AP:EvaluateAuctionAutoBuy(cand1, opts)
        local ok2, c2 = AP:EvaluateAuctionAutoBuy(cand2, opts)
        assert(ok1 == false and c1 == "bought" and ok2 == true,
            "40.26a: Buying primeLot 5001 must NOT mark distinct lot 5002 as bought! got c1=" .. tostring(c1) .. " ok2=" .. tostring(ok2) .. " (" .. tostring(c2) .. ")")

        -- Simulate BLIZZ_BUY rejection system message rolling back optimistic sessionBought["77302:0"]
        eng.sessionBought["77302:0"] = true
        eng.boughtCount = 1
        eng.spentCopper = 50000
        eng.lastBlizzBuy = { dkey = "77302:0", buyout = 50000, stats = 0, at = _G._TIME }
        _G._FireEvent("CHAT_MSG_SYSTEM", "У вас недостаточно денег.")
        assert(eng.sessionBought["77302:0"] == nil and eng.boughtCount == 0 and eng.spentCopper == 0,
            "40.26b: Blizzard auction failure CHAT_MSG_SYSTEM must revert optimistic bought state! got bought=" .. tostring(eng.boughtCount))
        eng.boughtLotIds = {}
        eng.sessionBought = {}
        eng.lastBlizzBuy = nil

        -- 40.26c: Phantom BLIZZ_BUY where PlaceAuctionBid silently fails (no money spent, UI_ERROR_MESSAGE or timeout) must NOT mark bought!
        local oAF2, oGNAI2, oGAII2, oGAIL2, oPAB2, oGM2 =
            _G.AuctionFrame, _G.GetNumAuctionItems, _G.GetAuctionItemInfo, _G.GetAuctionItemLink, _G.PlaceAuctionBid, _G.GetMoney
        _G.AuctionFrame = { IsShown = function() return true end }
        _G.GetNumAuctionItems = function() return 1, 1 end
        _G.GetAuctionItemInfo = function() return "ФантомЛот", nil, 1, 2, 1, 0, 0, 0, 40000, 40000, 0, "SellerX", nil, "SellerX", 0, 0, 77303 end
        _G.GetAuctionItemLink = function() return "|cff1eff00|Hitem:77303:0:0:0:0:0:0:0:80|h[ФантомЛот]|h|r" end
        _G.PlaceAuctionBid = function() end -- silently does nothing!
        _G.GetMoney = function() return 500000 end
        eng.boughtCount = 0
        eng.failedCount = 0
        eng.spentCopper = 0
        eng.sessionBought = {}
        eng.state = "BLIZZ_BUY"
        eng.singleMode = true
        eng.singleTargetMax = 40000
        eng.waitUntil = 0
        eng.curItem = { itemId = 77303, name = "ФантомЛот", buyout = 40000, isNew = true, randProp = 0, gainNowStats = 5, dedupKey = "77303:0", auctionIndex = 1 }
        _G._TIME = _G._TIME + 5
        for _, fr in ipairs(_G._FRAMES) do
            if fr._scripts and fr._scripts.OnUpdate then pcall(fr._scripts.OnUpdate, fr, 0.2) end
        end
        assert(eng.state == "BLIZZ_WAIT_RESULT" and eng.sessionBought["77303:0"] == nil and eng.boughtCount == 0,
            "40.26c-1: BLIZZ_BUY without gold deduction must wait in BLIZZ_WAIT_RESULT and NOT mark bought!")
        _G._TIME = _G._TIME + 3.0
        for _, fr in ipairs(_G._FRAMES) do
            if fr._scripts and fr._scripts.OnUpdate then pcall(fr._scripts.OnUpdate, fr, 0.2) end
        end
        assert(eng.state == "IDLE" and eng.sessionBought["77303:0"] == nil and eng.boughtCount == 0 and eng.failedCount == 1,
            "40.26c-2: Timed out phantom BLIZZ_BUY must reject cleanly without fake bought/spent state!")
        eng.failedCount = 0
        eng.singleMode = false
        eng.curItem = nil
        _G.AuctionFrame, _G.GetNumAuctionItems, _G.GetAuctionItemInfo, _G.GetAuctionItemLink, _G.PlaceAuctionBid, _G.GetMoney =
            oAF2, oGNAI2, oGAII2, oGAIL2, oPAB2, oGM2

        -- 40.26d: Transient busy/throttle BID error must schedule retry instead of blacklisting failedLotIds!
        local oPAH40 = _G.PrimeAH
        local oPAF40 = _G.PrimeAuctionHouseFrame
        _G.PrimeAuctionHouseFrame = { IsShown = function() return true end }
        _G.PrimeAH = { serverOk = true, frame = _G.PrimeAuctionHouseFrame }
        eng.failedLotIds = {}
        eng.state = "BUY_WAIT_RESULT"
        eng.pendingBid = {
            item = { itemId = 77304, name = "ТестТроттл", dedupKey = "77304:0", gainNowStats = 4 },
            lot = { id = 8881, buyout = 10000 },
            moneyBefore = 500000,
        }
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t0\tСлишком часто, подождите", "WHISPER", UnitName("player"))
        assert(eng.state == "BUY_SEND_BID" and eng.pendingBid ~= nil and not eng.failedLotIds[8881],
            "40.26d: Transient AH BID throttle must retry in BUY_SEND_BID instead of blacklisting lot 8881! state=" .. tostring(eng.state))
        eng.state = "IDLE"
        eng.pendingBid = nil
        eng.failedLotIds = {}
        _G.PrimeAH, _G.PrimeAuctionHouseFrame = oPAH40, oPAF40

        -- 40.26e: Busy buyBtn click must NOT leak through to SearchByName!
        local af40 = _G.AP_AuctionFrame
        if af40 and af40.rows and af40.rows[1] and af40.rows[1].buyBtn then
            local oPAH40e, oPAF40e = _G.PrimeAH, _G.PrimeAuctionHouseFrame
            local searchCalled = false
            _G.PrimeAuctionHouseFrame = { IsShown = function() return true end }
            _G.PrimeAH = { serverOk = true, frame = _G.PrimeAuctionHouseFrame, SearchByName = function() searchCalled = true end }
            local r1 = af40.rows[1]
            r1._it = { itemId = 77305, name = "ТестКлик", buyout = 10000 }
            r1._buyAction = "busy"
            r1.buyBtn:Enable()
            r1.buyBtn._scripts.OnClick(r1.buyBtn, "LeftButton")
            assert(not searchCalled and eng.statusText == "Дождитесь завершения текущей операции",
                "40.26e: Clicking buyBtn while busy must NOT fall through to SearchByName!")
            r1._it = nil
            r1._buyAction = nil
            eng.statusText = ""
            _G.PrimeAH, _G.PrimeAuctionHouseFrame = oPAH40e, oPAF40e
        end
    end

    -- 40.27: Valdris activeEquippedRestore / pending state cleared cleanly on window reopen (OnShow) & retry cap
    do
        local AP = _G.AttuneParser
        local vp = AP.serverSync.valdris
        local shownHooked = vp.hookedFrame
        local oIPF, oGCNS, oGCIL, oGCII, oGIL = _G.ItemProgressFrame, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo, _G.GetInventoryItemLink
        local oPCI, oECI = _G.PickupContainerItem, _G.EquipCursorItem
        local fakeIpf = CreateFrame("Frame")
        fakeIpf:Show()
        _G.ItemProgressFrame = fakeIpf
        AP.serverSync.tryHookValdris()

        -- Stuck restore/return states that previously froze Valdris even after closing & reopening window:
        vp.activeEquippedRestore = { invSlot = 1, entry = 77310, sfx = 0, bag = 0, slot = 1 }
        vp.activeBankReturn = { entry = 77311, sfx = 0, bag = 0, slot = 2 }
        vp.pendingUnequip = { at = _G._TIME }
        vp.pendingBankTake = { at = _G._TIME }
        vp.pendingBankReturn = { at = _G._TIME }
        vp.pendingRelocate = { at = _G._TIME }
        vp.deferredDo = { at = _G._TIME }

        fakeIpf:Hide()
        fakeIpf:Show() -- Fires hooked OnShow -> must clear all transient/stuck unequip/restore states!
        assert(vp.activeEquippedRestore == nil and vp.activeBankReturn == nil and vp.pendingBankReturn == nil and vp.pendingRelocate == nil and vp.deferredDo == nil,
            "40.27a: Reopening ItemProgressFrame (OnShow) must clear all stuck unequip/restore/relocate state!")

        -- 40.27b: Right-click rescan (goBtn) also clears stuck transient states!
        local bar = _G.AP_ValdrisAutoBar
        vp.activeEquippedRestore = { invSlot = 1, entry = 77310, sfx = 0, bag = 0, slot = 1 }
        vp.pendingRelocate = { at = _G._TIME }
        vp.inFlightDo = { at = _G._TIME }
        if bar and bar.goBtn and bar.goBtn._scripts and bar.goBtn._scripts.OnClick then
            bar.goBtn._scripts.OnClick(bar.goBtn, "RightButton")
        end
        assert(vp.activeEquippedRestore == nil and vp.pendingRelocate == nil and vp.inFlightDo == nil,
            "40.27b: Right-click rescan on Valdris goBtn must clear stuck unequip/restore/inFlight states!")

        -- 40.27c: Locked bag slot on activeEquippedRestore must time out after > 4s instead of freezing RunValdrisStep forever!
        _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
        _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "item:60061:0:0:0:0:0:0" or nil end
        _G.GetContainerItemInfo = function() return nil, 1, true end -- persistently locked slot!
        _G.GetInventoryItemLink = function() return nil end
        _G.PickupContainerItem = function() end
        _G.EquipCursorItem = function() end
        AP.forgeBag = { [0] = { [1] = 3 } }
        AP.forgeBagEid = { [0] = { [1] = 60061 } }
        vp.activeEquippedRestore = { invSlot = 6, entry = 60061, sfx = 0, bag = 0, slot = 1, startedAt = _G._TIME - 5.0, lockWaitAt = _G._TIME - 2.0 }
        vp.running = true
        local ok40c, why40c = AP:RunValdrisStep()
        assert(vp.activeEquippedRestore == nil,
            "40.27c: Locked bag slot during RestoreActiveEquippedItem must clear activeEquippedRestore after >4s timeout! ok=" .. tostring(ok40c) .. " why=" .. tostring(why40c))
        vp.running = false
        vp.pending = false
        vp.activeEquippedRestore = nil
        AP.forgeBag = {}
        AP.forgeBagEid = {}

        -- 40.27d: ItemProgressItemSlot locking upgraded tier-3 item slot must unlock immediately via RightButton without 5s hang!
        local oSlot, oClick, oAutoEq, oCHI = _G.ItemProgressItemSlot, _G.ItemProgressSlot_OnClick, _G.AutoEquipCursorItem, _G.CursorHasItem
        local slotHeldLocked = true
        local restoredToInv = nil
        local hasCursor = false
        _G.ItemProgressItemSlot = {
            hasItem = true,
            GetName = function() return "ItemProgressItemSlot" end,
        }
        _G.ItemProgressSlot_OnClick = function(self, btn)
            if self == _G.ItemProgressItemSlot and btn == "RightButton" then
                self.hasItem = false
                slotHeldLocked = false
            end
        end
        _G.CursorHasItem = function() return hasCursor end
        _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
        _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1 and not restoredToInv) and "item:60062:0:0:0:0:0:0" or nil end
        _G.GetContainerItemInfo = function(b, s) return nil, 1, slotHeldLocked end
        _G.GetInventoryItemLink = function(u, inv) return (u == "player" and inv == 5 and restoredToInv) and "item:60062:0:0:0:0:0:0" or nil end
        _G.PickupContainerItem = function(b, s)
            if not slotHeldLocked and b == 0 and s == 1 and not restoredToInv then hasCursor = true end
        end
        _G.EquipCursorItem = function(inv)
            if hasCursor and inv == 5 then
                hasCursor = false
                restoredToInv = 5
            end
        end
        AP.forgeBag = { [0] = { [1] = 3 } }
        AP.forgeBagEid = { [0] = { [1] = 60062 } }
        vp.activeEquippedRestore = { invSlot = 5, entry = 60062, sfx = 0, bag = 0, slot = 1 }
        vp.running = true
        local ok40d, why40d = AP:RunValdrisStep()
        assert(not slotHeldLocked and restoredToInv == 5 and vp.activeEquippedRestore == nil,
            "40.27d: ItemProgressItemSlot lock after tier-3 upgrade must release immediately and re-equip in 1 step! slotLocked=" .. tostring(slotHeldLocked) .. " inv=" .. tostring(restoredToInv) .. " ok=" .. tostring(ok40d) .. " why=" .. tostring(why40d))

        -- 40.27e: If EquipCursorItem(invSlot) fails leaving item on cursor, AutoEquipCursorItem fallback equips it cleanly!
        restoredToInv = nil
        hasCursor = false
        local autoEquipUsed = false
        _G.EquipCursorItem = function() end -- simulate EquipCursorItem failure leaving CursorHasItem=true
        _G.AutoEquipCursorItem = function()
            if hasCursor then
                autoEquipUsed = true
                hasCursor = false
                restoredToInv = 5
            end
        end
        vp.activeEquippedRestore = { invSlot = 5, entry = 60063, sfx = 0, bag = 0, slot = 1 }
        vp.running = true
        _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1 and not restoredToInv) and "item:60063:0:0:0:0:0:0" or nil end
        _G.GetInventoryItemLink = function(u, inv) return (u == "player" and inv == 5 and restoredToInv) and "item:60063:0:0:0:0:0:0" or nil end
        AP.forgeBag = { [0] = { [1] = 3 } }
        AP.forgeBagEid = { [0] = { [1] = 60063 } }
        AP:RunValdrisStep()
        assert(autoEquipUsed and restoredToInv == 5 and vp.activeEquippedRestore == nil,
            "40.27e: AutoEquipCursorItem fallback must equip restored item when EquipCursorItem leaves cursor full!")

        -- 40.27f: Async EquipCursorItem (server confirm pending) + equip_settle gap + distinct bag slot + BAG_UPDATE burst protection!
        local oIncEq = AP:GetSetting("valdrisIncludeEquipped")
        local oPII = _G.PickupInventoryItem
        local oGetItemInfo = _G.GetItemInfo
        local oCAIS = _G.CustomAttuneItemStatus
        AP:SetSetting("valdrisIncludeEquipped", true)
        _G.CustomAttuneItemStatus = function(eid, tier)
            if eid == 60064 then return (tier == 0), false, nil, true end
            return false, false, nil, false
        end
        local invLinks = { [5] = nil, [8] = "item:60064:0:0:0:0:0:0" }
        local bagLinks = { [0] = { [1] = "item:60063:0:0:0:0:0:0", [2] = nil } }
        local bagCursor = nil
        local eqCalls = 0
        _G.GetContainerNumSlots = function(b) return (b == 0) and 2 or 0 end
        _G.GetContainerItemLink = function(b, s) return bagLinks[b] and bagLinks[b][s] or nil end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        _G.GetInventoryItemLink = function(u, inv) return (u == "player") and invLinks[inv] or nil end
        _G.GetItemInfo = function(arg)
            return "TestGear", tostring(arg), 4, 245, "Armor", "Plate", 1, "", "INVTYPE_FEET", "Interface\\Icons\\INV_Boots"
        end
        _G.CursorHasItem = function() return bagCursor ~= nil end
        _G.ClearCursor = function() bagCursor = nil end
        _G.PickupContainerItem = function(b, s)
            if not bagCursor and bagLinks[b] and bagLinks[b][s] then
                bagCursor = bagLinks[b][s]
                bagLinks[b][s] = nil
            elseif bagCursor and not (bagLinks[b] and bagLinks[b][s]) then
                bagLinks[b][s] = bagCursor
                bagCursor = nil
            end
        end
        _G.EquipCursorItem = function(inv)
            eqCalls = eqCalls + 1
            bagCursor = nil -- async: invLinks[inv] NOT yet updated until server confirms!
        end
        _G.PickupInventoryItem = function(inv)
            if not bagCursor and invLinks[inv] then
                bagCursor = invLinks[inv]
                invLinks[inv] = nil
            end
        end
        AP.forgeBag = { [0] = { [1] = 3 } }
        AP.forgeEquip = { [8] = 0 }
        vp.activeEquippedRestore = { invSlot = 5, entry = 60063, sfx = 0, bag = 0, slot = 1 }
        vp.lastRestoreTryAt = 0
        vp.nextSwapAt = 0
        vp.running = true
        -- Step 1: equips async, keeps activeEquippedRestore until invLinks[5] arrives, BAG_UPDATE burst must NOT burn restoreTries!
        AP:RunValdrisStep()
        AP:RunValdrisStep()
        AP:RunValdrisStep()
        assert(eqCalls == 1 and vp.activeEquippedRestore ~= nil and vp.activeEquippedRestore.confirmWaiting == true,
            "40.27f-1: Async EquipCursorItem must await server equip confirm without burning restoreTries! eqCalls=" .. tostring(eqCalls))
        -- Server confirms slot 5 equipped -> clears restore cleanly and waits equip_settle before unequipping slot 8!
        invLinks[5] = "item:60063:0:0:0:0:0:0"
        local _, why40f2 = AP:RunValdrisStep()
        assert(vp.activeEquippedRestore == nil and why40f2 == "equip_settle" and invLinks[8] ~= nil,
            "40.27f-2: Must yield equip_settle gap before unequipping next equipped item! why=" .. tostring(why40f2))
        -- Advance past equip_settle -> slot 8 unequips into slot 2 (avoiding just-restored slot 1!)
        _G._TIME = _G._TIME + 0.15
        local ok40f3, why40f3 = AP:RunValdrisStep()
        assert(ok40f3 and why40f3 == "unequip" and bagLinks[0][2] == "item:60064:0:0:0:0:0:0" and bagLinks[0][1] == nil,
            "40.27f-3: Next equipped item must unequip cleanly into bag 0:2 avoiding recently-restored slot 0:1! why=" .. tostring(why40f3) .. " b1=" .. tostring(bagLinks[0][1]) .. " b2=" .. tostring(bagLinks[0][2]))
        _G.PickupInventoryItem = oPII
        _G.GetItemInfo = oGetItemInfo
        _G.CustomAttuneItemStatus = oCAIS
        AP:SetSetting("valdrisIncludeEquipped", oIncEq)

        -- 40.27g: First q_timeout must retry once cleanly without skipping; locked remaining bag slot unlocks before 'done'
        vp.skip = {}
        vp.skipItem = {}
        vp.queryTimeouts = {}
        vp.inFlightQuery = { key = "0:1:item:60065:0:0:0:0:0:0:0", bag = 0, slot = 1, link = "item:60065:0:0:0:0:0:0", entry = 60065, sfx = 0, forge = 0, at = _G._TIME - 0.9 }
        vp.running = true
        _G.GetContainerNumSlots = function() return 0 end
        local ok40g1, why40g1 = AP:RunValdrisStep()
        assert(ok40g1 == false and why40g1 == "query_retry" and vp.skip["0:1:item:60065:0:0:0:0:0:0:0"] == nil,
            "40.27g-1: First inFlightQuery timeout at 0.75s must retry cleanly inside 2.15s cooldown! why=" .. tostring(why40g1))

        vp.inFlightQuery = nil
        vp.endUnlockTried = false
        local lockedEnd = true
        _G.ItemProgressItemSlot = {
            hasItem = true,
            GetName = function() return "ItemProgressItemSlot" end,
        }
        _G.ItemProgressSlot_OnClick = function(_, btn)
            if btn == "RightButton" then lockedEnd = false end
        end
        _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
        _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "item:60065:0:0:0:0:0:0" or nil end
        _G.GetContainerItemInfo = function() return nil, 1, lockedEnd end
        local ok40g2, why40g2 = AP:RunValdrisStep()
        assert(ok40g2 == true and why40g2 == "unlock_retry" and not lockedEnd and vp.running == true,
            "40.27g-2: Remaining locked bag slot must unlock via ClearValdrisSlotIfLocked before stopping! why=" .. tostring(why40g2))

        vp.running = false
        vp.pending = false
        vp.activeEquippedRestore = nil
        vp.nextSwapAt = 0
        vp.lastRestoreBag, vp.lastRestoreSlot, vp.lastRestoreAt = nil, nil, 0
        AP.forgeBag = {}
        AP.forgeBagEid = {}
        AP.forgeEquip = {}
        _G.ItemProgressItemSlot, _G.ItemProgressSlot_OnClick, _G.AutoEquipCursorItem, _G.CursorHasItem = oSlot, oClick, oAutoEq, oCHI

        _G.ItemProgressFrame, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo, _G.GetInventoryItemLink = oIPF, oGCNS, oGCIL, oGCII, oGIL
        _G.PickupContainerItem, _G.EquipCursorItem = oPCI, oECI
        vp.hookedFrame = shownHooked
    end

    -- 40.28: Comprehensive Valdris Forging, Auto-Unequip, ItemBank & Auto-Equip FPS Audit Regressions
    do
        local AP = _G.AttuneParser
        local vp = AP.serverSync.valdris
        local oIPF = _G.ItemProgressFrame
        local oGCNS, oGCIL, oGCII = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo
        local oGIL, oGII, oCAIS = _G.GetInventoryItemLink, _G.GetItemInfo, _G.CustomAttuneItemStatus
        local oSSM, oSAM, oPCI, oECI = _G.SendServerMessage, _G.SendAddonMessage, _G.PickupContainerItem, _G.EquipCursorItem
        local oIncB, oIncE = AP:GetSetting("valdrisIncludeBank"), AP:GetSetting("valdrisIncludeEquipped")
        local oEqBags, oCHI4028 = AP:GetSetting("ibEquipFromBags"), _G.CursorHasItem
        local oAbsSet = _G.CustomAttuneAbsorbedSet

        -- 40.28a: Only Mor'Kel is account-wide. Status 9 can mean the class cannot use this
        --         item, so it only applies to this login. NO_RULE is tier-specific.
        --         Also verify IPROG_TIER_KNOWN guard: st=26/9/2 with cur=0 must NEVER overwrite AP.forgeBag[0][1]=2!
        AttuneParserDB = AttuneParserDB or {}
        AttuneParserDB.valdrisKnownSkip = { [2265] = 9, [50015] = 10, [48640] = 21 }
        _G.ItemProgressFrame = { IsShown = function() return true end }
        _G.GetContainerNumSlots = function(b) return (b == 0) and 3 or 0 end
        _G.GetContainerItemLink = function(b, s)
            if b == 0 and s == 1 then return "item:50015:0:0:0:0:0:0" end
            if b == 0 and s == 2 then return "item:47099:0:0:0:0:0:0" end
            if b == 0 and s == 3 then return "item:2265:0:0:0:0:0:0" end
            return nil
        end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        _G.GetItemInfo = function(arg)
            local s = tostring(arg or "")
            if s:find("2265", 1, true) then return "Топор Камнедробов", "item:2265:0:0:0:0:0:0", 2, 13, 8, "Оружие", "Одноручные топоры", 1, "INVTYPE_WEAPON", "tex" end
            if s:find("3196", 1, true) then return "Наточенный полуторный меч", "item:3196:0:0:0:0:0:589:0:80", 2, 18, 13, "Оружие", "Двуручные мечи", 1, "INVTYPE_2HWEAPON", "tex" end
            if s:find("50015", 1, true) then return "Пояс кольца крови", "item:50015:0:0:0:0:0:0", 4, 264, 80, "Доспехи", "Кольчуга", 1, "INVTYPE_WAIST", "tex" end
            if s:find("47099", 1, true) then return "Сапоги содрогающейся земли", "item:47099:0:0:0:0:0:0", 4, 258, 80, "Доспехи", "Кольчуга", 1, "INVTYPE_FEET", "tex" end
            if s:find("60091", 1, true) then return "Кузнечный жар", "item:60091:0:0:0:0:0:0", 4, 200, 80, "Доспехи", "Аксессуар", 1, "INVTYPE_TRINKET", "tex" end
            if s:find("60092", 1, true) then return "Тестовый шлем", "item:60092:0:0:0:0:0:0", 4, 232, 80, "Доспехи", "Ткань", 1, "INVTYPE_HEAD", "tex" end
            return oGII(arg)
        end
        _G.CustomAttuneItemStatus = function(eid, forge, sfx)
            if eid == 50015 or eid == 47099 or eid == 2265 then return (forge == 0), false, 0, true end
            return false, false, 0, false
        end
        AP:SetSetting("valdrisIncludeBank", false)
        AP:SetSetting("valdrisIncludeEquipped", false)
        AP.forgeBag, AP.forgeBagEid = {}, {}
        vp.running, vp.skip, vp.skipItem, vp.skipItemAny, vp.sessionNoRule = false, {}, {}, {}, {}
        vp.blockedByTier, vp.blockedRules, vp.absorbedMaxSession = {}, {}, {}
        local c4028a, t4028a = AP:GetValdrisCandidates(3)
        assert(t4028a == 3, "40.28a1: Legacy status 9 and tier-dependent 10 cannot block this character! got=" .. tostring(t4028a))
        AP.forgeBag = { [0] = { [1] = 2 } }
        AP.forgeBagEid = { [0] = { [1] = 50015 } }
        -- st=26 (REFUND_LOCKED) and st=9 (NOT_ELIGIBLE) are NOT in IPROG_TIER_KNOWN -> must NOT clobber AP.forgeBag[0][1]=2 to 0!
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:1:7001:50015:0:0:0:0:26\t\tВозврат", "WHISPER", UnitName("player"))
        assert(AP.forgeBag[0][1] == 2, "40.28a1b: Non-TIER_KNOWN status (26) must NOT overwrite AP.forgeBag to 0! got=" .. tostring(AP.forgeBag[0][1]))
        AP.forgeBag, AP.forgeBagEid = {}, {}
        vp.refundBlocked, vp.refundBlockedByEntry = {}, {}
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:1:7001:50015:0:3:0:0:10\t\tНет правила", "WHISPER", UnitName("player"))
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:2:7002:47099:0:0:0:0:9\t\tНе улучшается", "WHISPER", UnitName("player"))
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:2:7003:60099:0:0:1:0:21\t\tМоркель", "WHISPER", UnitName("player"))
        assert(AttuneParserDB.valdrisKnownSkip[60099] == 21 and not AttuneParserDB.valdrisKnownSkip[47099],
            "40.28a2: Only status 21 can be persisted across characters!")
        assert(vp.sessionNoRule["50015:3"] == 10 and AP.forgeBag[0][1] == 3, "40.28a3: st=10 (NO_RULE) must be tracked per-tier in sessionNoRule and update forgeBag via IPROG_TIER_KNOWN!")
        -- Now place a tier-0 copy of 50015 in 0:1: tier-3 NO_RULE on 50015 must NOT block tier-0 50015, while a current st=9 skips 47099 only!
        AP.forgeBag[0][1] = 0
        local c4028a2, t4028a2 = AP:GetValdrisCandidates(3)
        assert(t4028a2 == 2 and c4028a2[1].eid ~= 47099 and c4028a2[2].eid ~= 47099, "40.28a4: Tier-3 NO_RULE (10) on 50015 must NOT block tier-0 50015, while a current st=9 skips 47099 only! got=" .. tostring(t4028a2))
        AttuneParserDB.valdrisKnownSkip = nil
        vp.classDenied = nil

        -- 40.28b: Zero hallucination — strict CustomAttuneItemStatus truth (no entry-only absSet/serverAbsorbedItems override),
        --         PRIME_ItemBank it.flags (bit 0 usable + bit 4 attunable), ATC_NoAttune (ATTBL_1209), passive whisper observer,
        --         and consecutive query-timeout circuit breaker!
        local oNoAtt = _G.ATC_NoAttune
        local oVarTot = _G.PrimeAttuneVarTotal
        local oAbsTier = _G.CustomAttuneAbsorbedTier
        local oSrvAbs = AP.serverAbsorbedItems
        AP.forgeBag, AP.forgeBagEid = {}, {}
        vp.refundBlocked, vp.sessionNoRule = {}, {}
        _G.CustomAttuneAbsorbedSet = { [3196] = true, [60091] = true, [60092] = true }
        AP.serverAbsorbedItems = { [3196] = true, [60091] = true, [60092] = true }
        _G.PrimeAttuneVarTotal = { [3196] = 55 }
        _G.CustomAttuneAbsorbedTier = function(eid, sfx)
            if eid == 3196 and sfx == 589 then return nil end -- suffix 589 NOT absorbed!
            return nil
        end
        _G.ATC_NoAttune = function(_, eid) return (eid == 60092) end
        _G.GetContainerNumSlots = function(b) return (b == 0) and 2 or 0 end
        _G.GetContainerItemLink = function(b, s)
            if b == 0 and s == 1 then return "item:3196:0:0:0:0:0:589:0:80" end -- unabsorbed suffix 589 despite absSet[3196]=true!
            if b == 0 and s == 2 then return "item:60092:0:0:0:0:0:0" end -- ATTBL_1209 blacklisted!
            return nil
        end
        _G.CustomAttuneItemStatus = function(eid, forge, sfx)
            if eid == 3196 then return false, false, 0, true end -- unabsorbed copy!
            if eid == 60091 then return (forge == 0), false, 0, true end -- absorbed tier 0!
            if eid == 60092 then return true, false, 0, true end -- even if stub says true, ATC_NoAttune blocks!
            return false, false, 0, false
        end
        local oPibB = _G.PRIME_ItemBank
        _G.PRIME_ItemBank = { items = {
            { guid = 71001, entry = 60091, forge = 0, suffix = 0, flags = 1,  link = "item:60091:0:0:0:0:0:0" }, -- missing bit 4 (not attunable!)
            { guid = 71002, entry = 60091, forge = 0, suffix = 0, flags = 16, link = "item:60091:0:0:0:0:0:0" }, -- missing bit 0 (wrong class!)
            { guid = 71003, entry = 60091, forge = 0, suffix = 0, flags = 17, link = "item:60091:0:0:0:0:0:0" }, -- bit 0 + bit 4 OK!
        } }
        AP:SetSetting("valdrisIncludeBank", true)
        local c4028b, t4028b = AP:GetValdrisCandidates(3)
        assert(t4028b == 1 and c4028b[1].ibGuid == 71003,
            "40.28b1: Must reject unabsorbed 3196:589 (no absSet override!), ATC_NoAttune 60092, and bad IB flags (1,16), keeping only flags=17 (71003)! got tot=" .. tostring(t4028b))
        -- Verify Auto-Put ClassifyBagItem also trusts CustomAttuneItemStatus (3196:589 is 'need', NOT falsely 'done'!)
        AP:SetSetting("ibAutoPutMode", "unabsorbed")
        local pSum4028b = AP:GetItemBankPutSummary(true)
        assert((pSum4028b.eligibleCount or 0) == 1 and (pSum4028b.keptUpgrade or 0) == 0,
            "40.28b2: Auto-Put must treat unabsorbed 3196:589 as 'need' (never override CustomAttuneItemStatus with absSet) and skip ATC_NoAttune 60092! elig=" .. tostring(pSum4028b.eligibleCount) .. " kept=" .. tostring(pSum4028b.keptUpgrade))

        -- Verify passive SendServerMessage hook updates AP._lastAddonWhispAt so native Custom_Attune ACMSG_FORGE_SYNC paces Valdris!
        AP:SetSetting("valdrisIncludeBank", false)
        _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
        _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "item:60091:0:0:0:0:0:0" or nil end
        local sent4028b = {}
        _G.SendServerMessage = function(p, m) sent4028b[#sent4028b + 1] = { p = p, m = m } end
        AP.InstallWhisperObserver()
        _G._TIME = _G._TIME + 5.0
        AP._lastAddonWhispAt = 0
        vp.lastDoSentAt, vp.lastIbSendAt, vp.lastSyncAt, vp.bagForgeSyncExpectedAt = 0, 0, 0, 0
        _G.SendServerMessage("ACMSG_FORGE_SYNC") -- simulates native Custom_Attune sync!
        assert(math.abs((AP._lastAddonWhispAt or 0) - _G._TIME) < 0.01,
            "40.28b3: Passive hooksecurefunc on SendServerMessage must record native client whisper timestamp!")
        sent4028b = {}
        vp.running = true
        vp.skip, vp.skipItem, vp.skipItemAny, vp.readyInfo, vp.queryTimeouts = {}, {}, {}, {}, {}
        vp.inFlightQuery, vp.inFlightDo, vp.consecQueryTimeouts = nil, nil, 0
        vp.nextDoAt = 0
        local okW40b, whyW40b = AP:RunValdrisStep()
        assert(okW40b == false and whyW40b == "query_wait" and #sent4028b == 0,
            "40.28b4: Immediately after native SendServerMessage(ACMSG_FORGE_SYNC), Valdris must return query_wait! got=" .. tostring(whyW40b))

        -- Verify consecutive query-timeout circuit breaker sends resync at #2 and stops cleanly at #3!
        vp.consecQueryTimeouts = 1
        vp.queryTimeouts = { ["0:1:item:60091:0:0:0:0:0:0:0"] = 1 }
        vp.inFlightQuery = { key = "0:1:item:60091:0:0:0:0:0:0:0", bag = 0, slot = 1, link = "item:60091:0:0:0:0:0:0", entry = 60091, sfx = 0, forge = 0, at = _G._TIME - 2.5 }
        _G._TIME = _G._TIME + 1.0
        sent4028b = {}
        AP:RunValdrisStep()
        assert(vp.consecQueryTimeouts == 2 and sent4028b[1] and sent4028b[1].p == "ACMSG_IPROG_SYNC",
            "40.28b5: 2nd consecutive query timeout must send ACMSG_IPROG_SYNC resync probe! consec=" .. tostring(vp.consecQueryTimeouts))
        vp.running = true
        vp.queryTimeouts = { ["0:1:item:60091:0:0:0:0:0:0:0"] = 1 }
        vp.inFlightQuery = { key = "0:1:item:60091:0:0:0:0:0:0:0", bag = 0, slot = 1, link = "item:60091:0:0:0:0:0:0", entry = 60091, sfx = 0, forge = 0, at = _G._TIME - 2.5 }
        local okBrk, whyBrk = AP:RunValdrisStep()
        assert(okBrk == false and whyBrk == "query_storm_stop" and vp.running == false,
            "40.28b6: 3rd consecutive query timeout must trigger circuit breaker stop! why=" .. tostring(whyBrk))

        _G.PRIME_ItemBank = oPibB
        _G.ATC_NoAttune = oNoAtt
        _G.PrimeAttuneVarTotal = oVarTot
        _G.CustomAttuneAbsorbedTier = oAbsTier
        _G.SendServerMessage = oSSM
        AP.serverAbsorbedItems = oSrvAbs
        _G.CustomAttuneAbsorbedSet = oAbsSet
        vp.consecQueryTimeouts = 0
        vp.bagForgeSyncExpectedAt = 0

        -- 40.28c: Idle GetValdrisCandidates counts locked ItemProgressItemSlot item; endUnlockRetries waits >1 tick before stopping
        _G.CustomAttuneItemStatus = function(eid, forge)
            if eid == 60091 then return (forge == 2), false, 0, true end
            return false, false, 0, false
        end
        AP.forgeBag = { [0] = { [1] = 2 } }
        AP.forgeBagEid = { [0] = { [1] = 60091 } }
        _G.GetContainerItemInfo = function() return nil, 1, true end -- locked!
        vp.running = false
        local cIdleLk, tIdleLk = AP:GetValdrisCandidates(3)
        assert(tIdleLk == 1 and cIdleLk[1].eid == 60091,
            "40.28c1: Idle Valdris count must include bag item locked in ItemProgressItemSlot! got=" .. tostring(tIdleLk))
        -- During running, multi-tick unlock waits (endUnlockRetries 1..5) instead of stopping on 2nd tick if server takes 100ms to unlock
        vp.running = true
        vp.endUnlockRetries = 0
        local okU1, whyU1 = AP:RunValdrisStep()
        local okU2, whyU2 = AP:RunValdrisStep()
        assert(okU1 == true and whyU1 == "unlock_retry" and okU2 == true and whyU2 == "unlock_retry" and vp.running == true,
            "40.28c2: Locked bag slot must retry unlock across multiple ticks instead of premature done! w1=" .. tostring(whyU1) .. " w2=" .. tostring(whyU2))
        vp.running = false

        -- 40.28d: ResolvePendingRelocate resolves identical-link in-place item at 0.25s instead of 2.5s stall, and CheckPendingBankReturn retries on 1.5s timeout!
        _G.GetContainerItemInfo = function() return nil, 1, false end
        vp.pendingRelocate = {
            entry = 60091, sfx = 0, newGuid = 9001,
            fromBag = 0, fromSlot = 1, rBag = 0, rSlot = 0, -- server sentinel 0:0
            to = 3, beforeLinks = { [1] = "item:60091:0:0:0:0:0:0" }, at = _G._TIME - 0.30,
        }
        vp.running = true
        local okRel, whyRel = AP:RunValdrisStep()
        assert(vp.pendingRelocate == nil and AP.forgeBag[0][1] == 3,
            "40.28d1: In-place recreation with sentinel 0:0 must resolve after 0.25s instead of stalling 2.5s! why=" .. tostring(whyRel))
        vp.running = false
        vp.pendingBankReturn = { bag = 0, slot = 1, entry = 60091, sfx = 0, link = "item:60091:0:0:0:0:0:0", retries = 0, at = _G._TIME - 1.6 }
        vp.activeBankReturn = nil
        vp.running = true
        _G._TIME = _G._TIME + 1.0
        AP:RunValdrisStep()
        assert(vp.activeBankReturn ~= nil and vp.activeBankReturn.retries == 1,
            "40.28d2: Timed-out pendingBankReturn must re-queue activeBankReturn instead of abandoning item in bag!")
        vp.running, vp.activeBankReturn, vp.pendingBankReturn = false, nil, nil

        -- 40.28e: Auto-Equip FPS protection: O(17) fast-exit when all slots are busy (0 IB/bag scans!) + EquipCandidateFromBag preserves displaced forge tier
        local ibScanCalls = 0
        local fakeIb400 = {}
        for idx = 1, 200 do
            fakeIb400[idx] = { guid = 80000 + idx, entry = 60092, forge = 0, suffix = 0, flags = 49, link = "item:60092:0:0:0:0:0:0" }
        end
        local oPib = _G.PRIME_ItemBank
        _G.PRIME_ItemBank = { items = fakeIb400 }
        _G.GetInventoryItemLink = function(_, sid) return "item:60092:0:0:0:0:0:0" end -- all 17 slots hold unabsorbed 60092!
        _G.CustomAttuneItemStatus = function(eid, forge)
            if eid == 60092 then
                ibScanCalls = ibScanCalls + 1
                return false, false, 0, true -- unabsorbed!
            end
            return true, false, 0, true
        end
        _G.GetContainerNumSlots = function() return 0 end
        AP:SetSetting("ibAutoEquip", true)
        AP.serverSync.ibEq.loginGraceUntil = 0
        AP.serverSync.ibEq.graceUntil = 0
        AP.serverSync.ibEq.inFlightGuid = nil
        _G.ItemProgressFrame = { IsShown = function() return false end }
        vp.pauseEquipUntil = 0
        ibScanCalls = 0
        local okBusy, rBusy = AP:RunItemBankAutoEquip(false)
        assert(okBusy == false and rBusy == "no_candidates" and ibScanCalls <= 18,
            "40.28e1: When all 17 equipped slots are busy, auto-equip must O(17) fast-exit without scanning 200 IB items! calls=" .. tostring(ibScanCalls))

        -- EquipCandidateFromBag preserves displaced equipped item's forge tier into its new bag slot!
        AP:SetSetting("ibEquipFromBags", true)
        AP.forgeEquip = { [1] = 2 }
        AP.forgeEquipEid = { [1] = 60091 }
        AP.forgeBag, AP.forgeBagEid = {}, {}
        _G.PRIME_ItemBank = { items = {} }
        _G.GetInventoryItemLink = function(_, sid)
            if sid == 1 then return "item:60091:0:0:0:0:0:0" end -- absorbed Tier 2 in HeadSlot!
            return nil
        end
        _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
        _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "item:60092:0:0:0:0:0:0" or nil end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        _G.CustomAttuneItemStatus = function(eid, forge)
            if eid == 60091 then return (forge == 2), false, 0, true end
            if eid == 60092 then return false, false, 0, true end
            return true, false, 0, true
        end
        local curHold = false
        _G.CursorHasItem = function() return curHold end
        _G.PickupContainerItem = function() curHold = true end
        _G.EquipCursorItem = function() curHold = false end
        _G._TIME = _G._TIME + 2.0
        local okBgSwap, whyBgSwap = AP:RunItemBankAutoEquip(true)
        assert(okBgSwap == true and whyBgSwap == "equipped_bag" and AP.forgeBag[0] and AP.forgeBag[0][1] == 2 and AP.forgeBagEid[0][1] == 60091 and AP.forgeEquip[1] == 0 and AP.forgeEquipEid[1] == 60092,
            "40.28e2: EquipCandidateFromBag must preserve displaced tier-2 item (60091) into AP.forgeBag[0][1]=2! why=" .. tostring(whyBgSwap) .. " fb=" .. tostring(AP.forgeBag[0] and AP.forgeBag[0][1]))

        -- 40.28f: Classic ilvl-21 0/2 Astral Dust (NO_RESOURCES, anyZero=true) must NOT block all Tier-3 items globally!
        --         It must block only ruleN, deprioritize same (tier,qual,ilvl/15) bracket, and immediately jump to WotLK ilvl-245 Tier 2->3!
        local oSort4028 = AP:GetSetting("valdrisSort")
        local oIIL4028 = _G.IsInventoryItemLocked
        AP:SetSetting("valdrisSort", "worst")
        AP:SetSetting("valdrisIncludeBank", false)
        AP:SetSetting("valdrisIncludeEquipped", false)
        _G.ItemProgressFrame = { IsShown = function() return true end }
        _G.GetItemInfo = function(arg)
            local s = tostring(arg or "")
            if s:find("60095", 1, true) then return "Киянка Трогга", "item:60095:0:0:0:0:0:0", 2, 21, 16, "Оружие", "Дробящее", 1, "INVTYPE_2HWEAPON", "tex" end
            if s:find("60096", 1, true) then return "Боевой молот упорства", "item:60096:0:0:0:0:0:0", 2, 22, 17, "Оружие", "Дробящее", 1, "INVTYPE_WEAPON", "tex" end
            if s:find("60097", 1, true) then return "Пояс ЛК 245", "item:60097:0:0:0:0:0:0", 4, 245, 80, "Доспехи", "Ткань", 1, "INVTYPE_WAIST", "tex" end
            if s == "11083" then return "Астральная пыль" end
            return oGII(arg)
        end
        _G.GetContainerNumSlots = function(b) return (b == 0) and 3 or 0 end
        _G.GetContainerItemLink = function(b, s)
            if b == 0 and s == 1 then return "item:60095:0:0:0:0:0:0" end
            if b == 0 and s == 2 then return "item:60096:0:0:0:0:0:0" end
            if b == 0 and s == 3 then return "item:60097:0:0:0:0:0:0" end
            return nil
        end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        _G.CustomAttuneItemStatus = function(eid, forge)
            if eid == 60095 or eid == 60096 or eid == 60097 then return (forge == 2), false, 0, true end
            return false, false, 0, false
        end
        AP.forgeBag = { [0] = { [1] = 2, [2] = 2, [3] = 2 } }
        AP.forgeBagEid = { [0] = { [1] = 60095, [2] = 60096, [3] = 60097 } }
        local sent4028f = {}
        _G.SendServerMessage = function(p, m) sent4028f[#sent4028f + 1] = { p = p, m = m } end
        _G.SendAddonMessage = function(p, m) sent4028f[#sent4028f + 1] = { p = p, m = m } end
        _G._TIME = _G._TIME + 5.0
        vp.hello = vp.hello or { proto = 2, maxTier = 3, throttleMs = 2000, rules = 120, enabled = true }
        vp.nextDoAt, vp.lastDoSentAt, vp.lastIbSendAt, vp.lastSyncAt = 0, 0, 0, 0
        AP._lastAddonWhispAt = 0
        local okStF = AP:StartValdrisAutoUpgrade()
        assert(okStF == true and sent4028f[#sent4028f] and sent4028f[#sent4028f].p == "ACMSG_IPROG_QUERY" and sent4028f[#sent4028f].m == "0:1",
            "40.28f1: sort=worst must query Classic ilvl-21 60095 (0:1) first! got=" .. tostring(sent4028f[#sent4028f] and sent4028f[#sent4028f].m))
        -- Server replies st=13 (NO_RESOURCES), rule=205, 0/2 Astral Dust (11083,2,0 -> anyZero=true!)
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_INFO", "0:1:8101:60095:0:2:3:205:13\t11083,2,0\tНет ресурсов", "WHISPER", UnitName("player"))
        assert(not vp.blockedByTier[3] and vp.blockedRules[205] == true and vp.noResDeprio and vp.noResDeprio["3:2:1"] == true,
            "40.28f2: 0/2 Astral Dust must NOT set blockedByTier[3], MUST block rule 205 & deprioritize bracket 3:2:1!")
        _G._TIME = _G._TIME + 0.50
        sent4028f = {}
        local okNxtF, whyNxtF = AP:RunValdrisStep()
        assert(okNxtF == true and whyNxtF == "query" and sent4028f[1] and sent4028f[1].m == "0:3",
            "40.28f3: Must jump IMMEDIATELY over deprioritized Classic ilvl-22 (0:2) straight to WotLK ilvl-245 (0:3)! got=" .. tostring(sent4028f[1] and sent4028f[1].m))
        vp.running = false
        vp.inFlightQuery = nil
        vp.noResDeprio = {}
        AP:SetSetting("valdrisSort", oSort4028)

        -- 40.28g: RestoreActiveEquippedItem waits cleanly without burning restoreTries when IsInventoryItemLocked(invSlot) is true
        local invLockedG = true
        _G.IsInventoryItemLocked = function(slot) return (slot == 6) and invLockedG or false end
        _G.GetInventoryItemLink = function() return nil end
        _G.GetContainerNumSlots = function(b) return (b == 0) and 1 or 0 end
        _G.GetContainerItemLink = function(b, s) return (b == 0 and s == 1) and "item:60097:0:0:0:0:0:0" or nil end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        vp.activeEquippedRestore = { invSlot = 6, entry = 60097, sfx = 0, bag = 0, slot = 1, knownForge = 2, restoreTries = 0 }
        vp.lastRestoreTryAt = 0
        _G._TIME = _G._TIME + 1.0
        AP:StopValdrisAutoUpgrade(nil) -- triggers RestoreActiveEquippedItem while invSlot 6 is locked
        assert(vp.activeEquippedRestore ~= nil and (vp.activeEquippedRestore.restoreTries or 0) == 0,
            "40.28g1: Locked inventory slot must wait without burning restoreTries! tries=" .. tostring(vp.activeEquippedRestore and vp.activeEquippedRestore.restoreTries))
        invLockedG = false
        _G._TIME = _G._TIME + 0.30
        local eqCalledG = false
        _G.PickupContainerItem = function() curHold = true end
        _G.EquipCursorItem = function(sl) if sl == 6 then curHold = false; eqCalledG = true end end
        AP:StopValdrisAutoUpgrade(nil)
        assert(eqCalledG == true, "40.28g2: Once inventory slot unlocks, RestoreActiveEquippedItem must equip item cleanly!")
        vp.activeEquippedRestore = nil
        _G.IsInventoryItemLocked = oIIL4028

        -- 40.28h: Uncached ATC_NoAttune (ATTBL_1209) in CanHeroAbsorb & Auto-Equip, cross-rule zeroReagents O(1) skip,
        --         and Valdris summary bagCount/bankCount/equipCount breakdown!
        local oNoAttH = _G.ATC_NoAttune
        _G.ATC_NoAttune = function(_, eid) return (eid == 44731 or eid == 60098) end
        AP:InvalidateCaches(false)
        local uH, aH, rH = AP:CanHeroAbsorb(44731) -- no link, uncached in GetItemInfo!
        assert(uH == false and aH == false and rH == "no_attune",
            "40.28h1: CanHeroAbsorb(eid) without link/cache must respect ATC_NoAttune (ATTBL_1209 / 44731)! got=" .. tostring(uH) .. "/" .. tostring(rH))
        -- Cross-rule zeroReagents: rule 205 hits 0/2 reagent 11083 -> rule 206 (also needing 11083) skips immediately in O(1)!
        vp.running = true
        vp.ruleByItem = { ["60096:2"] = 206 }
        vp.ruleCostByRule = { [206] = { { entry = 11083, need = 2, have = 0 } } }
        vp.zeroReagents = { [11083] = true }
        vp.blockedRules = { [205] = true }
        vp.skip, vp.skipItem, vp.skipItemAny, vp.blockedByTier = {}, {}, {}, {}
        _G.GetContainerNumSlots = function(b) return (b == 0) and 2 or 0 end
        _G.GetContainerItemLink = function(b, s)
            if b == 0 and s == 1 then return "item:60096:0:0:0:0:0:0" end -- rule 206 needs zero-reagent 11083 -> skip!
            if b == 0 and s == 2 then return "item:60097:0:0:0:0:0:0" end -- WotLK item -> kept!
            return nil
        end
        _G.GetContainerItemInfo = function() return nil, 1, false end
        _G.CustomAttuneItemStatus = function(eid, forge)
            if eid == 60096 or eid == 60097 then return (forge == 2), false, 0, true end
            return false, false, 0, false
        end
        AP.forgeBag = { [0] = { [1] = 2, [2] = 2 } }
        AP.forgeBagEid = { [0] = { [1] = 60096, [2] = 60097 } }
        AP:SetSetting("valdrisIncludeBank", false)
        AP:SetSetting("valdrisIncludeEquipped", false)
        local cH, tH = AP:GetValdrisCandidates(3)
        assert(tH == 1 and cH[1].eid == 60097 and vp.blockedRules[206] == true,
            "40.28h2: Cross-rule zeroReagents must immediately skip rule 206 (60096) in O(1) without querying! got tot=" .. tostring(tH))
        -- Verify GetValdrisUpgradeSummary bagCount/bankCount/equipCount breakdown
        vp.running = false
        vp.zeroReagents, vp.blockedRules = {}, {}
        _G.PRIME_ItemBank = { items = {
            { guid = 72001, entry = 60097, forge = 2, suffix = 0, flags = 17, link = "item:60097:0:0:0:0:0:0" },
        } }
        _G.GetInventoryItemLink = function(_, sid) return (sid == 6) and "item:60097:0:0:0:0:0:0" or nil end
        AP.forgeEquip = { [6] = 2 }
        AP.forgeEquipEid = { [6] = 60097 }
        AP:SetSetting("valdrisIncludeBank", true)
        AP:SetSetting("valdrisIncludeEquipped", true)
        local sumH = AP:GetValdrisUpgradeSummary(false)
        assert(sumH.totalEligible == 4 and sumH.bagCount == 2 and sumH.bankCount == 1 and sumH.equipCount == 1,
            "40.28h3: GetValdrisUpgradeSummary must expose exact bag/bank/equip breakdown! got=" .. tostring(sumH.bagCount) .. "/" .. tostring(sumH.bankCount) .. "/" .. tostring(sumH.equipCount))
        _G.ATC_NoAttune = oNoAttH
        vp.ruleByItem, vp.ruleCostByRule, vp.zeroReagents = nil, nil, nil

        -- Cleanup 40.28
        _G.PRIME_ItemBank = oPib
        _G.ItemProgressFrame = oIPF
        _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo = oGCNS, oGCIL, oGCII
        _G.GetInventoryItemLink, _G.GetItemInfo, _G.CustomAttuneItemStatus = oGIL, oGII, oCAIS
        _G.SendServerMessage, _G.SendAddonMessage, _G.PickupContainerItem, _G.EquipCursorItem = oSSM, oSAM, oPCI, oECI
        _G.CustomAttuneAbsorbedSet = oAbsSet
        AP:SetSetting("valdrisIncludeBank", oIncB)
        AP:SetSetting("valdrisIncludeEquipped", oIncE)
        AP:SetSetting("ibEquipFromBags", oEqBags)
        _G.CursorHasItem = oCHI4028
        vp.recentUpgradedSlot = nil
        vp.sessionNoRule = {}
    end
    ''')

    # 40.29: Global anti-flood whisper pacing (IBEquip, IBSplit, Auction, zoneReqFrame, TalorianTP), WhereItems sync parity, burst event coalescing
    lua.execute(r'''
    do
        local AP = _G.AttuneParser
        local SS = AP.serverSync
        local oSAM29, oSSM29 = _G.SendAddonMessage, _G.SendServerMessage
        local oPWH29, oNoAtt29, oAbsT29, oCAIS29, oPib29 = _G.PRIME_WhereItems, _G.ATC_NoAttune, _G.CustomAttuneAbsorbedTier, _G.CustomAttuneItemStatus, _G.PRIME_ItemBank
        local sent29 = {}
        _G.SendAddonMessage = function(p, b)
            sent29[#sent29 + 1] = { p = p, b = b }
        end
        _G.SendServerMessage = function(p, b)
            sent29[#sent29 + 1] = { p = p, b = b }
        end

        -- 40.29a: ASMSG_IB_ADD syncs SS.wh.ibg & SS.wh.ib + RequestWhereItemsSync(false) skips duplicate when PRIME_WhereItems is live
        SS.wh.ib, SS.wh.ibg, SS.wh.loaded, SS.wh.lastReqAt = {}, {}, false, 0
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IB_ADD", "99101:60123:0:0:0:0:0:1:0:17:100:0:0", "WHISPER", UnitName("player"))
        assert(SS.wh.ibg[99101] == 60123 and SS.wh.ib[60123] == 1,
            "40.29a1: ASMSG_IB_ADD must keep SS.wh.ibg and SS.wh.ib synchronized!")
        SS.wh.loaded = false
        SS.wh.lastReqAt = 0
        _G.PRIME_WhereItems = { ib = { [60123] = 1 }, bk = {}, pl = {} }
        _G._TIME = _G._TIME + 30.0
        local reqDup = AP:RequestWhereItemsSync(false)
        assert(reqDup == false and SS.wh.loaded == true,
            "40.29a2: RequestWhereItemsSync(false) must skip duplicate ACMSG_WH_SYNC when PRIME_WhereItems already has data!")
        _G.PRIME_WhereItems = nil

        -- 40.29b: Burst coalescing on ASMSG_WV2_WBOSS & ASMSG_MORKEL_SET (10 packets -> 1 UI callback, synchronous data!)
        local burstFires = 0
        local cb29 = function(_, tag)
            if tag == "ASMSG_WV2_WBOSS" or tag == "ASMSG_MORKEL_SET" then burstFires = burstFires + 1 end
        end
        AP:RegisterCallback("SERVER_SYNC_UPDATED", cb29)
        for bi = 1, 6 do
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_WV2_WBOSS", "1\t" .. bi .. "\t0\t" .. (910059 + bi) .. "\t0\t0\t0\tБосс" .. bi, "WHISPER", UnitName("player"))
        end
        assert(SS.wb.names[910065] == "Босс6" and burstFires == 0,
            "40.29b1: ASMSG_WV2_WBOSS must update SS.wb synchronously and coalesce SERVER_SYNC_UPDATED! fires=" .. tostring(burstFires))
        _G._TIME = _G._TIME + 0.12
        for _, fr in ipairs(_G._FRAMES or {}) do
            if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.12) end
        end
        assert(burstFires == 1, "40.29b2: Coalesced ASMSG_WV2_WBOSS burst must fire exactly once! got=" .. tostring(burstFires))

        -- 40.29c: IBSplit respects AP._whisperHoldUntil, AP._lastAddonWhispAt, ATC_NoAttune & suffix-exact CustomAttuneAbsorbedTier
        _G.ATC_NoAttune = function(_, eid) return eid == 60201 end
        _G.CustomAttuneItemStatus = function(eid, forge, sfx)
            if eid == 60202 then return (forge == 0), false, 0, true end
            if eid == 60203 then return true, false, 0, true end
            return false, false, 0, false
        end
        _G.CustomAttuneAbsorbedTier = function(eid, sfx)
            if eid == 60202 and sfx == 11 then return 0 end -- not T3! must keep 1 copy for forge
            if eid == 60203 then return 3 end
            return -1
        end
        _G.PRIME_ItemBank = {
            dspSkill = 300, dspBatch = true, sfxBatch = true,
            items = {
                { guid = 99201, entry = 60201, suffix = 0, forge = 0, dsp = 50, flags = 17, link = "item:60201:0:0:0:0:0:0" },
                { guid = 99202, entry = 60202, suffix = 11, forge = 0, dsp = 50, flags = 17, link = "item:60202:0:0:0:0:0:11" },
                { guid = 99203, entry = 60203, suffix = 0, forge = 3, dsp = 50, flags = 17, link = "item:60203:0:0:0:0:0:0" },
            },
        }
        local sp29 = AP:GetItemBankSplitPlan(true)
        assert(sp29.available == true and sp29.totalCount == 1 and sp29.keptForge == 1 and sp29.first.entry == 60203,
            "40.29c1: IBSplit must ignore ATC_NoAttune (60201), keep non-T3 suffix item (60202:11), and split only T3 (60203)! tot=" .. tostring(sp29.totalCount) .. " kept=" .. tostring(sp29.keptForge))
        SS.ibSplit.running = true
        SS.ibSplit.inFlightKind = nil
        SS.ibSplit.failUntil = {}
        SS.ibSplit.lastTryAt = 0
        AP._lastAddonWhispAt = _G._TIME
        AP._whisperHoldUntil = _G._TIME + 0.80
        sent29 = {}
        local okSpHold, rSpHold = AP:RunItemBankSplitStep()
        assert(okSpHold == false and rSpHold == "whisper_hold" and #sent29 == 0,
            "40.29c2: RunItemBankSplitStep must respect AP._whisperHoldUntil! got=" .. tostring(rSpHold))
        AP._whisperHoldUntil = 0
        local okSpRl, rSpRl = AP:RunItemBankSplitStep()
        assert(okSpRl == false and rSpRl == "rate_limit" and #sent29 == 0,
            "40.29c3: RunItemBankSplitStep must respect 0.34s global AP._lastAddonWhispAt gap! got=" .. tostring(rSpRl))
        SS.ib.dspBatch = true
        SS.ibSplit.inFlightKind = "split"
        SS.ibSplit.inFlightCount = 1
        SS.ibSplit.expected, SS.ibSplit.removed, SS.ibSplit.withdrawn = {}, 1, true
        SS.onDisperseResult("split", 1, 1, "")
        assert((SS.ibSplit.scheduledAt - _G._TIME) >= 0.33,
            "40.29c4: onIBSplitRes batch delay must be >=0.34s (above 250ms server anti-flood)! got=" .. tostring(SS.ibSplit.scheduledAt - _G._TIME))
        AP:StopItemBankSplit()

        -- 40.29d: zoneReqFrame pauses while AP.aucEngine is active (SCANNING)
        AP:QueueServerRequest("ACMSG_ATC_ZONE", "99999")
        local prevAucSt = AP.aucEngine.state
        AP.aucEngine.state = "SCANNING"
        AP._lastAddonWhispAt = 0
        AP._whisperHoldUntil = 0
        sent29 = {}
        _G._TIME = _G._TIME + 2.0
        for _, fr in ipairs(_G._FRAMES or {}) do
            if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.8) end
        end
        local zSentDuringAuc = 0
        for _, s in ipairs(sent29) do if s.p == "ACMSG_ATC_ZONE" and s.b == "99999" then zSentDuringAuc = zSentDuringAuc + 1 end end
        assert(zSentDuringAuc == 0, "40.29d: zoneReqFrame must pause background queries while Auction engine is active!")
        AP.aucEngine.state = prevAucSt

        -- Cleanup 40.29
        _G.PRIME_WhereItems, _G.ATC_NoAttune, _G.CustomAttuneAbsorbedTier, _G.CustomAttuneItemStatus, _G.PRIME_ItemBank = oPWH29, oNoAtt29, oAbsT29, oCAIS29, oPib29
        _G.SendAddonMessage, _G.SendServerMessage = oSAM29, oSSM29
        AP._whisperHoldUntil = 0
    end
    ''')

    if include_talorian:
        lua.execute(r'''
        do
            local AP = _G.AttuneParser
            local TTP = _G.TalorianTP
            local SC = TTP and TTP.serverCtrl
            if not SC then return end
            local oSAM29t, oPP29 = _G.SendAddonMessage, _G.PrimePepe
            local sent29t = {}
            _G.SendAddonMessage = function(p, b)
                sent29t[#sent29t + 1] = { p = p, b = b }
            end

            -- 40.29f1: SendPepeQueued must defer instead of colliding during AP._whisperHoldUntil / recent AP._lastAddonWhispAt
            _G._TIME = _G._TIME + 10.0
            AP._lastAddonWhispAt = _G._TIME
            AP._whisperHoldUntil = _G._TIME + 0.60
            sent29t = {}
            SC:SendPepeQueued("perks:4")
            assert(#sent29t == 0, "40.29f1: SendPepeQueued must queue instead of colliding during AP._whisperHoldUntil! got=" .. tostring(#sent29t))
            AP._whisperHoldUntil = 0
            for _ = 1, 2 do
                _G._TIME = _G._TIME + 0.55
                for _, fr in ipairs(_G._FRAMES or {}) do
                    if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.55) end
                end
            end
            local pepeFlushed = false
            for _, s in ipairs(sent29t) do if s.p == "ACMSG_PEPE" and s.b == "perks:4" then pepeFlushed = true end end
            assert(pepeFlushed, "40.29f2: Queued Pepe command must flush once global whisper channel clears!")

            -- 40.29f3: RequestAllStates(false) skips redundant ACMSG_PEPE req when PrimePepe global already loaded
            _G.PrimePepe = { cur = 1, mask = 3, sel = 1, slots = 2 }
            SC._lastReqAllAt = 0
            SC.pepe.loaded = false
            SC.pepe.mask = 0
            SC.pepe.cur = 0
            sent29t = {}
            _G._TIME = _G._TIME + 10.0
            SC:RequestAllStates(false)
            for _ = 1, 8 do
                _G._TIME = _G._TIME + 0.60
                for _, fr in ipairs(_G._FRAMES or {}) do
                    if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.60) end
                end
            end
            local pepeReqCnt = 0
            for _, s in ipairs(sent29t) do if s.p == "ACMSG_PEPE" and s.b == "req" then pepeReqCnt = pepeReqCnt + 1 end end
            assert(pepeReqCnt == 0 and SC.pepe.loaded == true and SC.pepe.mask == 3,
                "40.29f3: RequestAllStates(false) must skip redundant ACMSG_PEPE req when PrimePepe global is already populated! cnt=" .. tostring(pepeReqCnt))

            -- 40.29f4: OnUpdate ACMSG_PRIMERET get respects AP._whisperHoldUntil & Valdris busy
            TTP._comp.retLastReqAt = 0
            if SC.ret then SC.ret.lastRecvAt = 0 end
            TTP._comp.retReqPendingAt = _G._TIME
            AP._whisperHoldUntil = _G._TIME + 0.70
            sent29t = {}
            for _, fr in ipairs(_G._FRAMES or {}) do
                if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.05) end
            end
            local retHeld = 0
            for _, s in ipairs(sent29t) do if s.p == "ACMSG_PRIMERET" and s.b == "get" then retHeld = retHeld + 1 end end
            assert(retHeld == 0 and TTP._comp.retReqPendingAt > _G._TIME,
                "40.29f4: TalorianTP ACMSG_PRIMERET get must defer during AP._whisperHoldUntil! sent=" .. tostring(retHeld))
            AP._whisperHoldUntil = 0
            _G._TIME = _G._TIME + 1.0
            for _, fr in ipairs(_G._FRAMES or {}) do
                if fr._scripts and fr._scripts.OnUpdate and fr:IsShown() then fr._scripts.OnUpdate(fr, 0.10) end
            end
            for _, s in ipairs(sent29t) do if s.p == "ACMSG_PRIMERET" and s.b == "get" then retHeld = retHeld + 1 end end
            assert(retHeld == 1, "40.29f5: Deferred ACMSG_PRIMERET get must fire cleanly after hold expires! sent=" .. tostring(retHeld))

            _G.SendAddonMessage, _G.PrimePepe = oSAM29t, oPP29
        end
        ''')

    # 40.30: excludeGreen ("Без зелени") filter across GetZoneAnalysis, Standalone Instance Explorer, TopTab & TalorianAnalysisFrame
    lua.execute(r'''
    do
        local AP = _G.AttuneParser
        assert(AP.DEFAULT_SETTINGS.excludeGreen == false, "40.30a1: excludeGreen must default to false")
        local oGII30 = _G.GetItemInfo
        local oCAN30 = AP.CanHeroAbsorb
        local prevExclG = AP:GetSetting("excludeGreen")
        local prevSrvZ = AP.serverZoneItems[4987]

        local testGreenId = 999801 -- simulated green world-trash drop in Ruby Sanctum (q=2)
        local testEpicId  = 999802 -- simulated epic raid boss drop in Ruby Sanctum (q=4)
        _G.GetItemInfo = function(q)
            local id = AP.ExtractItemId(q)
            if id == testGreenId then
                return "Наплечники упыря", "|cff1eff00|Hitem:999801:0:0:0:0:0:0:0:80|h[Наплечники упыря]|h|r", 2, 182, 80, "Доспехи", "Кожа", 1, "INVTYPE_SHOULDER", "Interface\\Icons\\INV_Shoulder_01"
            elseif id == testEpicId then
                return "Тлеющая чешуя", "|cffa335ee|Hitem:999802:0:0:0:0:0:0:0:80|h[Тлеющая чешуя]|h|r", 4, 271, 80, "Доспехи", "Разное", 1, "INVTYPE_TRINKET", "Interface\\Icons\\INV_Misc_Scale_01"
            end
            return oGII30 and oGII30(q) or nil
        end
        AP.CanHeroAbsorb = function(self, eid, ...)
            if eid == testGreenId or eid == testEpicId then return true, true end
            return oCAN30(self, eid, ...)
        end

        assert(AP.IsItemGreenQuality(testGreenId) == true, "40.30a2: q=2 item must be detected as green")
        assert(AP.IsItemGreenQuality(testEpicId) == false, "40.30a3: q=4 item must NOT be detected as green")
        assert(AP.IsItemGreenQuality(999899) == false, "40.30a4: uncached unknown q=0 item must NOT be prematurely filtered")

        AP.serverZoneItems[4987] = {
            [testGreenId] = { suffix = 0, modeMask = 15, absorbed = false },
            [testEpicId]  = { suffix = 0, modeMask = 15, absorbed = false },
        }
        AP:SetSetting("excludeGreen", false)
        AP:InvalidateZoneCache(nil)
        local zaAll = AP:GetZoneAnalysis(4987, { scope = "hero", excludeHeavyQuests = false })
        local epBefore = AP._zoneEpoch or 0
        AP:SetSetting("excludeGreen", true)
        assert((AP._zoneEpoch or 0) > epBefore, "40.30b1: SetSetting('excludeGreen') must invalidate zoneCache and bump _zoneEpoch!")
        local zaNoG = AP:GetZoneAnalysis(4987, { scope = "hero", excludeHeavyQuests = false })
        assert(zaAll and zaNoG and zaNoG.totalPool < zaAll.totalPool,
            "40.30b2: excludeGreen=true must reduce zone totalPool by hiding green trash items! all=" .. tostring(zaAll and zaAll.totalPool) .. " noG=" .. tostring(zaNoG and zaNoG.totalPool))

        -- 40.30c: Standalone Instance Explorer ("Вещи по инстам") UI button & live item list filter
        AP:SetSetting("excludeGreen", false)
        local oTtpOpen30 = _G.TalorianTP_OpenAnalysisForZone
        _G.TalorianTP_OpenAnalysisForZone = nil
        AP:OpenInstanceItems(4987, "Рубиновое святилище")
        _G.TalorianTP_OpenAnalysisForZone = oTtpOpen30
        local instF = _G.AttuneParserInstanceFrame
        assert(instF and instF:IsShown() and instF.noGreenBtn, "40.30c1: Standalone Instance Explorer must expose noGreenBtn pill!")
        local function HasInstItem(id)
            for _, r in ipairs(instF.itemRows or {}) do
                if r:IsShown() and r.itemData and r.itemData.id == id then return true end
            end
            return false
        end
        instF.searchEdit:SetText("Наплечники упыря")
        instF.searchEdit._scripts.OnTextChanged(instF.searchEdit)
        AP._RefreshStandaloneInstance()
        assert(HasInstItem(testGreenId) == true, "40.30c2: Green item must appear when excludeGreen=false!")
        instF.noGreenBtn._scripts.OnClick(instF.noGreenBtn, "LeftButton")
        assert(AP:GetSetting("excludeGreen") == true and HasInstItem(testGreenId) == false,
            "40.30c3: Clicking noGreenBtn must set excludeGreen=true and hide green item immediately!")
        instF.searchEdit:SetText("Тлеющая чешуя")
        instF.searchEdit._scripts.OnTextChanged(instF.searchEdit)
        AP._RefreshStandaloneInstance()
        assert(HasInstItem(testEpicId) == true, "40.30c4: Epic raid item must stay visible when excludeGreen=true!")
        instF.searchEdit:SetText("")
        instF.searchEdit._scripts.OnTextChanged(instF.searchEdit)
        instF:Hide()

        -- Cleanup 40.30
        AP:SetSetting("excludeGreen", prevExclG == true)
        AP.serverZoneItems[4987] = prevSrvZ
        AP.CanHeroAbsorb = oCAN30
        _G.GetItemInfo = oGII30
        AP:InvalidateZoneCache(nil)
    end
    ''')

    if include_talorian:
        lua.execute(r'''
        do
            local AP = _G.AttuneParser
            local TTP = _G.TalorianTP
            if type(_G.TalorianTP_OpenAnalysisForZone) ~= "function" then return end
            local oGII30t = _G.GetItemInfo
            local oCAN30t = AP.CanHeroAbsorb
            local prevExclGt = AP:GetSetting("excludeGreen")
            local prevSrvZt = AP.serverZoneItems[4987]

            local gId, eId = 999811, 999812
            _G.GetItemInfo = function(q)
                local id = AP.ExtractItemId(q)
                if id == gId then
                    return "Палица горгульи", "|cff1eff00|Hitem:999811:0:0:0:0:0:0:0:80|h[Палица горгульи]|h|r", 2, 182, 80, "Оружие", "Дробящее", 1, "INVTYPE_WEAPON", "Interface\\Icons\\INV_Mace_01"
                elseif id == eId then
                    return "Обугленная чешуя", "|cffa335ee|Hitem:999812:0:0:0:0:0:0:0:80|h[Обугленная чешуя]|h|r", 4, 271, 80, "Доспехи", "Разное", 1, "INVTYPE_TRINKET", "Interface\\Icons\\INV_Misc_Scale_01"
                end
                return oGII30t and oGII30t(q) or nil
            end
            AP.CanHeroAbsorb = function(self, eid, ...)
                if eid == gId or eid == eId then return true, true end
                return oCAN30t(self, eid, ...)
            end
            AP.serverZoneItems[4987] = {
                [gId] = { suffix = 0, modeMask = 15, absorbed = false },
                [eId] = { suffix = 0, modeMask = 15, absorbed = false },
            }
            AP:SetSetting("excludeGreen", false)
            AP:InvalidateZoneCache(nil)
            _G.TalorianTP_OpenAnalysisForZone(4987, "Рубиновое святилище")
            local af = _G.TalorianAnalysisFrame
            assert(af and af:IsShown() and af.noGreenBtn, "40.30d1: TalorianAnalysisFrame must expose noGreenBtn pill!")
            af.noGreenBtn._scripts.OnClick(af.noGreenBtn, "LeftButton")
            assert(AP:GetSetting("excludeGreen") == true, "40.30d2: Clicking TalorianAnalysisFrame noGreenBtn must set AP excludeGreen=true!")
            af:Hide()

            AP:SetSetting("excludeGreen", prevExclGt == true)
            AP.serverZoneItems[4987] = prevSrvZt
            AP.CanHeroAbsorb = oCAN30t
            _G.GetItemInfo = oGII30t
            AP:InvalidateZoneCache(nil)
        end
        ''')

    # 40.31a: Rebuilt 12.12.2026 AttuneParser_Data.lua & Data2.lua sanity (runs in both integrated & standalone)
    d1_txt = open(os.path.join(AP_ROOT, "AttuneParser_Data.lua"), encoding="utf-8").read()
    d2_txt = open(os.path.join(AP_ROOT, "AttuneParser_Data2.lua"), encoding="utf-8").read()
    m_bi = re.search(r"items=(\d+),\s*wdbKnown=(\d+),\s*named=(\d+),\s*clsKnown=(\d+)", d1_txt)
    assert m_bi, "40.31a1: AttuneParser_Data.lua BuildInfo must include items, wdbKnown, named, clsKnown!"
    bi_items, bi_wdb, bi_named, bi_cls = (int(m_bi.group(i)) for i in range(1, 5))
    assert bi_items >= 20000 and bi_wdb >= 9000 and bi_named >= 20000 and bi_cls >= 3000, (
        f"40.31a2: Data.lua coverage regression! items={bi_items} wdb={bi_wdb} named={bi_named} cls={bi_cls}"
    )
    assert "T[744]=" not in d1_txt and "T[44731]=" not in d1_txt, "40.31a3: ATC_BL1209 / 44731 must be excluded from Data.lua!"
    assert 'T[40419]="4|1|3|4|213|80|0|0|0|4395|128|' in d1_txt, "40.31a4: Class-locked item 40419 must have allowCls=128!"
    assert 'Z[3842]={name="Крепость Бурь: Око"' in d1_txt and 'Z[65101]={name="Поиск подземелий"' in d1_txt, (
        "40.31a5: Zone 3842 and virtual zone 65101 must have proper Russian names!"
    )
    assert not re.search(r'Z\[\d+\]=\{name="Zone ', d1_txt), "40.31a6: Zero unnamed 'Zone N' entries allowed in Data.lua!"
    assert not re.search(r'S\[\d+\]="(?:[^"]*;)?9:', d2_txt), "40.31a7: st=9 overflow markers must be stripped from Data2.lua!"

    # 40.31b/c/d: Stats S8/H3 fix, 12.12 protocol/virtual zone guards, EJ excludeGreen + Trade tier sig
    lua.execute(r'''
    do
        local AP = _G.AttuneParser

        -- 40.31b: MapSlotEnchantSummaryToBucket S8 SpellPower & H3 DamageTaken must NOT corrupt dmgPct
        local oSE31 = _G.Custom_SlotEnchant
        _G.Custom_SlotEnchant = {
            SUM_ORDER = { "S1", "S7", "S8", "S9", "S10", "S11", "H1", "H2", "H3", "H4", "H5", "H6", "H7", "H8", "RUN" },
            SUM_LABEL = {
                S1 = "Strength", S7 = "Attack Power", S8 = "Spell Power", S9 = "Health", S10 = "Mana", S11 = "Armor",
                H1 = "All Damage", H2 = "Critical Damage", H3 = "Получаемый урон", H4 = "Вампиризм",
                H5 = "Угроза", H6 = "Блокирование", H7 = "Attack Speed", H8 = "Spell Speed", RUN = "Run Speed",
            },
            SummaryTotals = function()
                return { S1 = 5, S7 = 7, S8 = 12, S9 = 8, S10 = 9, S11 = 6, H1 = 10, H2 = 15, H3 = -5, H4 = 3, H5 = 20, H6 = 11, H7 = 4, H8 = 2, RUN = 8 }
            end,
            MyMap = {}, MyLevel = {}, Info = {}, SLOT_NAME = {},
        }
        local d31 = AP:CollectHeroStatsBreakdown({ diff = 0 })
        local sm = d31.slotEnchants and d31.slotEnchants.mods or {}
        assert(math.abs((sm.spPct or 0) - 12) < 0.01, "40.31b1: SlotEnchant S8 must map to spPct=12 (even on enUS labels)! got=" .. tostring(sm.spPct))
        assert(math.abs((sm.dmgPct or 0) - 10) < 0.01, "40.31b2: SlotEnchant H3 (-5% dmg taken) must NOT subtract from outgoing dmgPct (must stay 10)! got=" .. tostring(sm.dmgPct))
        assert(math.abs((d31.sim.dmgMultSlot or 0) - 1.10) < 0.001, "40.31b3: sim.dmgMultSlot must equal 1.10! got=" .. tostring(d31.sim.dmgMultSlot))
        assert(math.abs((sm.hpPct or 0) - 8) < 0.01 and math.abs((sm.armorPct or 0) - 6) < 0.01 and math.abs((sm.hastePct or 0) - 6) < 0.01 and math.abs((sm.critDmgPct or 0) - 15) < 0.01,
            "40.31b4: SlotEnchant S9/S11/H2/H7+H8 must map cleanly! hp=" .. tostring(sm.hpPct) .. " arm=" .. tostring(sm.armorPct) .. " haste=" .. tostring(sm.hastePct))
        _G.Custom_SlotEnchant = oSE31

        -- 40.31c: SOURCE_TYPES[10], ASMSG_ATC_ZONES/ZONE 999999 & 876 guards, AAS st=9 skip + AAZ fallback
        assert(AP.SOURCE_TYPES and AP.SOURCE_TYPES[10] == "Награда поиска подземелий",
            "40.31c1: AP.SOURCE_TYPES[10] must be 'Награда поиска подземелий'!")
        local prevSZ, prevSAZ, prevSZI = AP.serverZones, AP.serverAllZones, AP.serverZoneItems
        AP.serverZones = {}
        AP.serverAllZones = nil
        AP.serverZoneItems = {}
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_ZONES", "1\t999999:500:18000:Все зоны;876:1:1:Остров ГМ;4812:5:100:Цитадель Ледяной Короны", "WHISPER", UnitName("player"))
        assert(AP.serverZones[999999] == nil and AP.serverZones[876] == nil,
            "40.31c2: ASMSG_ATC_ZONES must NOT store 999999 or 876 in AP.serverZones!")
        assert(AP.serverAllZones and AP.serverAllZones.total == 18000 and AP.serverAllZones.remain == 500,
            "40.31c3: ASMSG_ATC_ZONES must store 999999 separately in AP.serverAllZones!")
        assert(AP.serverZones[4812] and AP.serverZones[4812].total == 100,
            "40.31c4: ASMSG_ATC_ZONES must still store normal zones like 4812!")
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_ZONE", "999999\t1\t50459:0:4:28:1:0:0", "WHISPER", UnitName("player"))
        _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_ZONE", "876\t1\t50459:0:4:28:1:0:0", "WHISPER", UnitName("player"))
        assert(AP.serverZoneItems[999999] == nil and AP.serverZoneItems[876] == nil,
            "40.31c5: ASMSG_ATC_ZONE must ignore 999999 and 876!")
        AP.serverZones, AP.serverAllZones, AP.serverZoneItems = prevSZ, prevSAZ, prevSZI

        local oAAS, oAAZ = _G.AAS, _G.AAZ
        local testEid = 999831
        _G.AAS = { [testEid] = "10:52003:65101:0:1:5000;9:0:0:0:17:0" }
        _G.AAZ = { [65101] = "Поиск подземелий" }
        AP._mem.sourceCache[testEid] = nil
        local srcM = AP:GetItemSources(testEid)
        assert(srcM and srcM.list and #srcM.list == 1 and srcM.list[1].st == 10 and srcM.list[1].zoneName == "Поиск подземелий",
            "40.31c6: GetItemSources AAS fallback must skip st=9 and resolve AAZ zoneName! cnt=" .. tostring(srcM and srcM.list and #srcM.list) .. " zn=" .. tostring(srcM and srcM.list and srcM.list[1] and srcM.list[1].zoneName))
        AP._mem.sourceCache[testEid] = nil
        _G.AAS, _G.AAZ = oAAS, oAAZ

        -- 40.31d: EJ overlay excludeGreen live refresh + Trade alert instanceTier change signature
        local oRefEJ = AP.RefreshEJOverlay
        local ejCalls = 0
        AP.RefreshEJOverlay = function(self, ...)
            ejCalls = ejCalls + 1
            return oRefEJ(self, ...)
        end
        local prevExcl31 = AP:GetSetting("excludeGreen")
        AP:SetSetting("excludeGreen", not (prevExcl31 == true))
        assert(ejCalls >= 1, "40.31d1: Toggling excludeGreen must trigger RefreshEJOverlay!")
        AP:SetSetting("excludeGreen", prevExcl31 == true)
        AP.RefreshEJOverlay = oRefEJ

        local oTradeF = _G.TradeFrame
        local oGetTr = AP.GetInspectTradeCandidates
        local oChat = AP.Chat
        local trAlerts = {}
        local curTier = 1
        _G.TradeFrame = CreateFrame("Frame", "TradeFrame")
        _G.TradeFrame:Show()
        AP.GetInspectTradeCandidates = function(_, ctx)
            if ctx == "TRADE" then
                return { { itemId = 999832, sfx = 0, instanceTier = curTier, quality = 4, name = "ТестМеч", canGainNow = true, gainNowPct = 20, gainNowStats = 50 } }
            end
            return {}
        end
        AP.Chat = function(msg)
            if tostring(msg or ""):find("Обмен", 1, true) then
                trAlerts[#trAlerts + 1] = msg
            end
        end
        _G._FireEvent("TRADE_CLOSED")
        AP:Fire("FORGE_VIEW_UPDATED", "TRADE")
        -- Same item & tier must deduplicate
        AP:Fire("FORGE_VIEW_UPDATED", "TRADE")
        -- Partner swaps to tier 2 of same itemId (same gainNowStats) -> must re-alert!
        curTier = 2
        AP:Fire("FORGE_VIEW_UPDATED", "TRADE")
        assert(#trAlerts == 2, "40.31d2: Trade alert must deduplicate same tier and re-alert when instanceTier changes (1 -> 2)! got=" .. tostring(#trAlerts))
        _G._FireEvent("TRADE_CLOSED")
        _G.TradeFrame = oTradeF
        AP.GetInspectTradeCandidates = oGetTr
        AP.Chat = oChat

        -- 40.32: ATREW_1129 Updated Milestones (ATM + Titanic + Zone Closure Rewards + Weekly Frost Cap + Milestones UI)
        do
            local prevMS = AP.serverMilestones
            local prevATZ = AP.serverAtz
            local prevNatATZ = _G.AttuneAtz
            local prevGCount = _G.CustomAttuneAbsorbedCount
            local prevSSM = _G.SendServerMessage
            local sentAtz = {}
            _G.SendServerMessage = function(p, b)
                sentAtz[#sentAtz + 1] = { p = p, b = b }
                if prevSSM then return prevSSM(p, b) end
            end
            _G.CustomAttuneAbsorbedCount = 1200
            _G.AttuneAtz = nil
            AP.serverMilestones = { loaded = false, count = 0, accCount = 0, list = {}, claimable = 0 }
            AP.serverAtz = { loaded = false, on = false, week = 0, cap = 0, titan = 0, tit = {}, byId = {}, lastReqAt = 0 }

            -- 40.32a: Parse ATM + ATZ_HEAD + ATZ_TIT + ATZ_LIST
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATM_LIST", "1200\t1\t10:1000:1:2:1:0:0:0;11:1500:0:0:0:1:0:1", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATZ_HEAD", "1\t80\t100\t180", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATZ_TIT", "1\t1:150:1:0:0:0:1:1;2:250:0:0:0:0:2:1", "WHISPER", UnitName("player"))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATZ_LIST", "1\t4812:120:0:0:2:15:30:1:3:1:1;4987:40:0:10:2:10:25:0:3:1:0", "WHISPER", UnitName("player"))

            local ms32 = AP:GetMilestonesSummary()
            assert(ms32.loaded == true and ms32.atzLoaded == true and ms32.atzOn == true,
                "40.32a1: Milestones summary must report loaded + atzOn!")
            assert(ms32.done == 1200 and ms32.titanDone == 180 and ms32.atzWeek == 80 and ms32.atzCap == 100 and ms32.atzLeft == 20,
                "40.32a2: ATZ head stats mismatch! titan=" .. tostring(ms32.titanDone) .. " wk=" .. tostring(ms32.atzWeek) .. "/" .. tostring(ms32.atzCap))
            assert(ms32.claimableMs == 1 and ms32.claimableTit == 1 and ms32.claimableZone == 2 and ms32.capBlockedZone == 1 and ms32.claimable == 4,
                "40.32a3: Claimable breakdown mismatch! ms=" .. tostring(ms32.claimableMs) .. " tit=" .. tostring(ms32.claimableTit) .. " zn=" .. tostring(ms32.claimableZone) .. " blk=" .. tostring(ms32.capBlockedZone))
            assert(ms32.nextNeed == 1500 and ms32.nextRemain == 300 and ms32.nextTitNeed == 250 and ms32.nextTitRemain == 70,
                "40.32a4: Next milestone & Titanic milestone remaining mismatch!")

            local zr4812 = AP:GetZoneAtzReward(4812)
            assert(zr4812 and zr4812.claimableN == true and zr4812.overCapN == false and zr4812.claimableT == true and zr4812.overCapT == true and zr4812.closedT == true,
                "40.32a5: GetZoneAtzReward(4812) must reflect normal claimable & Titanic over-cap!")

            -- 40.32b: ClaimAllMilestones respects weekly Frost Emblem cap (left=20: packs 15 frost + ATM 10 + TIT 1 = 3, skips 10 frost & 30 frost!)
            local qCnt = AP:ClaimAllMilestones()
            assert(qCnt == 3, "40.32b1: ClaimAllMilestones must pack 3 rewards fitting weekly cap (15 frost + ATM + TIT, skip 10 & 30 frost)! got=" .. tostring(qCnt))
            assert(AP:GetPendingClaimCount() >= 3, "40.32b2: Pending claim queue must hold >= 3 claims!")

            -- Simulate server ASMSG_ATZ_RESULT for 4812 normal (15 frost) and Titanic milestone #1
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATZ_RESULT", "0\t1\t4812\t15\t", "WHISPER", UnitName("player"))
            local msAfter1 = AP:GetMilestonesSummary()
            assert(msAfter1.atzWeek == 95 and msAfter1.atzLeft == 5 and msAfter1.claimableZone == 0 and msAfter1.capBlockedZone == 2,
                "40.32b3: After claiming 15 frost (week=95/100), remaining 10-frost zone must flip to capBlockedZone=2! wk=" .. tostring(msAfter1.atzWeek) .. " blk=" .. tostring(msAfter1.capBlockedZone))
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_ATZ_RESULT", "0\t3\t1\t0\tmail", "WHISPER", UnitName("player"))
            local msAfter2 = AP:GetMilestonesSummary()
            assert(msAfter2.claimableTit == 0 and msAfter2.gotTit == 1,
                "40.32b4: ASMSG_ATZ_RESULT kind=3 must mark Titanic milestone claimed!")

            -- 40.32d: Milestones UI drawer opens, renders all categories, switches filter pills without errors
            AP:OpenMilestonesFrame("all")
            local mf = _G.AttuneParserMilestonesFrame
            assert(mf and mf:IsShown() and mf.rows and mf.filterBtns and mf.filterBtns.zones,
                "40.32d1: AttuneParserMilestonesFrame must open cleanly with rows and filter pills!")
            assert(mf.rows[1]:IsShown() and (mf.sum1:GetText() or ""):find("180", 1, true),
                "40.32d2: Milestones frame must render rows and Titanic count 180 in summary strip!")
            mf.filterBtns.zones._scripts.OnClick(mf.filterBtns.zones, "LeftButton")
            assert(mf.rows[1]:IsShown(), "40.32d3: Zones filter pill must show closed zone reward rows!")
            mf:Hide()

            -- 40.32c: Zero-packet hydration from native _G.AttuneAtz
            AP.serverAtz = { loaded = false, on = false, week = 0, cap = 0, titan = 0, tit = {}, byId = {}, lastReqAt = 0 }
            _G.AttuneAtz = { loaded = true, on = true, week = 40, cap = 150, titan = 300, tit = {}, byId = {} }
            local beforeS = #sentAtz
            local msHyd = AP:GetMilestonesSummary()
            assert(msHyd.atzLoaded == true and msHyd.atzWeek == 40 and msHyd.atzCap == 150 and msHyd.titanDone == 300 and #sentAtz == beforeS,
                "40.32c1: GetMilestonesSummary must hydrate passively from _G.AttuneAtz with 0 packets!")

            -- Restore clean state
            _G.SendServerMessage = prevSSM
            _G.CustomAttuneAbsorbedCount = prevGCount
            _G.AttuneAtz = prevNatATZ
            AP.serverMilestones = prevMS
            AP.serverAtz = prevATZ
        end

        -- 40.33: Valdris BoE EQUIP_BIND_CONFIRM re-equip, equipConfirmAt anti-hang timeout, UI_ERROR_MESSAGE fast-fail & EquipItemByName fallback
        do
            local vp = AP.serverSync.valdris
            local oIPF33 = _G.ItemProgressFrame
            local oGCNS33, oGCIL33, oGCII33 = _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo
            local oGIL33, oGII33, oCAIS33 = _G.GetInventoryItemLink, _G.GetItemInfo, _G.CustomAttuneItemStatus
            local oPCI33, oECI33, oPII33, oAECI33 = _G.PickupContainerItem, _G.EquipCursorItem, _G.PickupInventoryItem, _G.AutoEquipCursorItem
            local oCHI33, oCC33, oEPI33, oEIBN33 = _G.CursorHasItem, _G.ClearCursor, _G.EquipPendingItem, _G.EquipItemByName
            local oSPD33, oSP1_33, oSP1B1_33, oSPH33 = _G.StaticPopupDialogs, _G.StaticPopup1, _G.StaticPopup1Button1, _G.StaticPopup_Hide
            local oChat33 = AP.Chat
            local oIncEq33 = AP:GetSetting("valdrisIncludeEquipped")

            local chat33 = {}
            AP.Chat = function(m) chat33[#chat33 + 1] = tostring(m or "") end
            _G.ItemProgressFrame = { IsShown = function() return true end }
            AP:SetSetting("valdrisIncludeEquipped", false)

            -- 40.33a: Recreated BoE gloves (36374) trigger EQUIP_BIND StaticPopup while CursorHasItem()==true -> confirmed on try #1!
            local bagLk = { [0] = { [1] = "item:36374:0:0:0:0:0:-36:0:80" } }
            local invLk = {}
            local cursorItem = nil
            local popupShown = false
            local popupData = nil
            local pendingEquipCalls = 0
            _G.GetContainerNumSlots = function(b) return (b == 0) and 4 or 0 end
            _G.GetContainerItemLink = function(b, s) return bagLk[b] and bagLk[b][s] or nil end
            _G.GetContainerItemInfo = function() return nil, 1, false end
            _G.GetInventoryItemLink = function(_, sl) return invLk[sl] end
            _G.GetItemInfo = function(arg)
                local s = tostring(arg or "")
                if s:find("36374", 1, true) then return "Рукавицы кракена", "item:36374:0:0:0:0:0:-36:0:80", 2, 178, 77, "Доспехи", "Кольчуга", 1, "INVTYPE_HAND", "tex" end
                if s:find("36413", 1, true) then return "Накидка из крашеной тафты", "item:36413:0:0:0:0:0:-20:0:80", 2, 170, 77, "Доспехи", "Ткань", 1, "INVTYPE_CLOAK", "tex" end
                return nil
            end
            _G.CustomAttuneItemStatus = function() return true, false, 100, true end
            _G.CursorHasItem = function() return cursorItem ~= nil end
            _G.ClearCursor = function() cursorItem = nil; popupShown = false end
            _G.PickupContainerItem = function(b, s)
                if bagLk[b] and bagLk[b][s] then cursorItem = { b = b, s = s, lk = bagLk[b][s] } end
            end
            _G.PickupInventoryItem = function() end
            _G.AutoEquipCursorItem = function() end
            _G.StaticPopupDialogs = { EQUIP_BIND = {}, AUTOEQUIP_BIND = {} }
            _G.StaticPopup_Hide = function() popupShown = false end
            _G.EquipPendingItem = function(sl)
                pendingEquipCalls = pendingEquipCalls + 1
                if cursorItem and sl then
                    invLk[sl] = cursorItem.lk
                    bagLk[cursorItem.b][cursorItem.s] = nil
                    cursorItem = nil
                end
                popupShown = false
            end
            _G.StaticPopup1 = { which = "EQUIP_BIND", data = 10, IsShown = function() return popupShown end, Hide = function() popupShown = false end }
            _G.StaticPopup1Button1 = { Click = function() _G.EquipPendingItem(popupData or 10) end }
            _G.EquipCursorItem = function(sl)
                if cursorItem then
                    -- Simulate WoW 3.3.5a BoE behavior: opens EQUIP_BIND popup while CursorHasItem() stays true!
                    popupShown = true
                    popupData = sl
                    _G.StaticPopup1.data = sl
                    _G._FireEvent("EQUIP_BIND_CONFIRM", sl)
                end
            end

            vp.running = true
            vp.skip = {}
            vp.skipItem = {}
            vp.skipItemAny = {}
            vp.blockedByTier = {}
            vp.inFlightQuery = nil
            vp.inFlightDo = { key = "0:1:item:36374:0:0:0:0:0:-36:0:80:2", bag = 0, slot = 1, guid = 9001, entry = 36374, sfx = -36, from = 2, to = 3, link = bagLk[0][1], at = _G._TIME }
            vp.activeEquippedRestore = { invSlot = 10, entry = 36374, sfx = -36, bag = 0, slot = 1 }
            vp.lastRestoreTryAt = 0
            AP.forgeBag = { [0] = { [1] = 2 } }
            AP.forgeBagEid = { [0] = { [1] = 36374 } }

            -- Fire ASMSG_IPROG_RESULT 2 -> 3
            _G._FireEvent("CHAT_MSG_ADDON", "ASMSG_IPROG_RESULT", "0:0:1:36374:2:3:9002\tOK", "WHISPER", UnitName("player"))
            assert(vp.activeEquippedRestore and vp.activeEquippedRestore.readyAt and vp.activeEquippedRestore.readyAt > _G._TIME,
                "40.33a1: ASMSG_IPROG_RESULT must set readyAt settle delay on activeEquippedRestore!")
            -- Immediate step waits settle; advancing 0.15s restores BoE 36374 via StaticPopup1Button1:Click() on try #1!
            _G._TIME = _G._TIME + 0.15
            AP:RunValdrisStep()
            assert(invLk[10] == "item:36374:0:0:0:0:0:-36:0:80" and vp.activeEquippedRestore == nil and pendingEquipCalls == 1,
                "40.33a2: BoE 36374 must confirm EQUIP_BIND and re-equip cleanly into slot 10 on try #1! inv=" .. tostring(invLk[10]) .. " calls=" .. tostring(pendingEquipCalls))
            for _, m in ipairs(chat33) do
                assert(not m:find("Не удалось надеть обратно", 1, true), "40.33a3: Must NOT emit re-equip failure message for BoE 36374! got=" .. m)
            end

            -- 40.33b: Recreated BoE cloak (36413) with EQUIP_BIND_CONFIRM but NO StaticPopup shown (custom UI) -> direct EquipPendingItem(15) fallback!
            bagLk = { [0] = { [2] = "item:36413:0:0:0:0:0:-20:0:80" } }
            invLk = {}
            cursorItem = nil
            popupShown = false
            pendingEquipCalls = 0
            _G.StaticPopupDialogs = nil
            _G.EquipCursorItem = function(sl)
                if cursorItem then
                    _G._FireEvent("EQUIP_BIND_CONFIRM", sl)
                end
            end
            vp.running = true
            vp.activeEquippedRestore = { invSlot = 15, entry = 36413, sfx = -20, bag = 0, slot = 2, knownForge = 3 }
            vp.lastRestoreTryAt = 0
            AP.forgeBag = { [0] = { [2] = 3 } }
            AP.forgeBagEid = { [0] = { [2] = 36413 } }
            AP:RunValdrisStep()
            assert(invLk[15] == "item:36413:0:0:0:0:0:-20:0:80" and vp.activeEquippedRestore == nil and pendingEquipCalls == 1,
                "40.33b: BoE 36413 without StaticPopup must confirm directly via EquipPendingItem(15)! inv=" .. tostring(invLk[15]) .. " calls=" .. tostring(pendingEquipCalls))

            -- 40.33c1: Anti-hang timeout when EquipCursorItem clears cursor without filling invSlot (must NOT loop forever!)
            bagLk = { [0] = { [1] = "item:36374:0:0:0:0:0:-36:0:80" } }
            invLk = {}
            cursorItem = nil
            chat33 = {}
            _G.EquipCursorItem = function() cursorItem = nil end
            vp.running = true
            vp.activeEquippedRestore = { invSlot = 10, entry = 36374, sfx = -36, bag = 0, slot = 1, knownForge = 3 }
            vp.lastRestoreTryAt = 0
            for _ = 1, 15 do
                AP:RunValdrisStep()
                if not vp.activeEquippedRestore then break end
                _G._TIME = _G._TIME + 0.50
            end
            assert(vp.activeEquippedRestore == nil, "40.33c1: equipConfirmAt loop must time out cleanly instead of hanging forever!")
            local sawFail33c = false
            for _, m in ipairs(chat33) do
                if m:find("Не удалось надеть обратно 36374", 1, true) then sawFail33c = true end
            end
            assert(sawFail33c, "40.33c2: Timed-out restore must report failure message cleanly!")

            -- 40.33c3: UI_ERROR_MESSAGE proficiency error during restore fails fast on try #1 with exact reason
            bagLk = { [0] = { [1] = "item:36374:0:0:0:0:0:-36:0:80" } }
            invLk = {}
            cursorItem = nil
            chat33 = {}
            _G.EquipCursorItem = function()
                _G._FireEvent("UI_ERROR_MESSAGE", "Вы никогда не сможете использовать этот предмет.")
            end
            vp.running = true
            vp.activeEquippedRestore = { invSlot = 10, entry = 36374, sfx = -36, bag = 0, slot = 1, knownForge = 3 }
            vp.lastRestoreTryAt = 0
            AP:RunValdrisStep()
            assert(vp.activeEquippedRestore == nil and chat33[1] and chat33[1]:find("никогда не сможете", 1, true),
                "40.33c3: Fatal UI_ERROR_MESSAGE during restore must fail fast on try #1 with exact WoW error! got=" .. tostring(chat33[1]))

            -- 40.33d: EquipItemByName fallback succeeds on retry #2 when cursor equip APIs leave cursor full (matchCount==1)
            bagLk = { [0] = { [1] = "item:36374:0:0:0:0:0:-36:0:80" } }
            invLk = {}
            cursorItem = nil
            local byNameCalls = 0
            _G.EquipCursorItem = function() end
            _G.EquipItemByName = function(lk, sl)
                byNameCalls = byNameCalls + 1
                invLk[sl] = lk
                bagLk[0][1] = nil
            end
            vp.running = true
            vp.activeEquippedRestore = { invSlot = 10, entry = 36374, sfx = -36, bag = 0, slot = 1, knownForge = 3 }
            vp.lastRestoreTryAt = 0
            AP:RunValdrisStep() -- try #1 leaves cursor full, clears cursor
            _G._TIME = _G._TIME + 0.30
            AP:RunValdrisStep() -- try #2 triggers EquipItemByName fallback -> succeeds!
            assert(invLk[10] == "item:36374:0:0:0:0:0:-36:0:80" and vp.activeEquippedRestore == nil and byNameCalls == 1,
                "40.33d: EquipItemByName fallback must recover on retry #2 when matchCount==1! inv=" .. tostring(invLk[10]) .. " calls=" .. tostring(byNameCalls))

            -- Restore all mocks cleanly
            vp.running = false
            vp.pending = false
            vp.activeEquippedRestore = nil
            vp.lastRestoreTryAt = 0
            vp._pendingBindSlot = nil
            vp._restoringEquip = false
            AP.forgeBag = {}
            AP.forgeBagEid = {}
            AP:SetSetting("valdrisIncludeEquipped", oIncEq33)
            AP.Chat = oChat33
            _G.ItemProgressFrame = oIPF33
            _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo = oGCNS33, oGCIL33, oGCII33
            _G.GetInventoryItemLink, _G.GetItemInfo, _G.CustomAttuneItemStatus = oGIL33, oGII33, oCAIS33
            _G.PickupContainerItem, _G.EquipCursorItem, _G.PickupInventoryItem, _G.AutoEquipCursorItem = oPCI33, oECI33, oPII33, oAECI33
            _G.CursorHasItem, _G.ClearCursor, _G.EquipPendingItem, _G.EquipItemByName = oCHI33, oCC33, oEPI33, oEIBN33
            _G.StaticPopupDialogs, _G.StaticPopup1, _G.StaticPopup1Button1, _G.StaticPopup_Hide = oSPD33, oSP1_33, oSP1B1_33, oSPH33
        end

        -- 40.34: Zero-spam /reload regression (passive login sync, AttuneAtlasDB hydration, cache-only auto scan, TTP passive login)
        do
            local oSSM34, oSAM34 = _G.SendServerMessage, _G.SendAddonMessage
            local oAtlasDB34, oRealmOK34 = _G.AttuneAtlasDB, _G.AttuneAtlasRealmOK
            local oPara34, oWH34 = _G.ParagonCore, _G.PRIME_WhereItems
            local oSD34 = _G.serverData
            local prevFM, prevAL, prevZL, prevZLv, prevSLv, prevSum, prevZones =
                AP.forgeMapLoaded, AP.serverAttuneLoaded, AP.serverZonesLoaded, AP.serverZonesLive, AP.serverSummaryLive, AP.serverSummary, AP.serverZones
            local prevAtz34, prevMs34 = AP.serverAtz, AP.serverMilestones
            local prevATCStats = _G.ATC_StatsLoaded

            -- Drain any existing queued requests first
            for _ = 1, 20 do _G._TickAll(0.60) end
            local sent34 = {}
            _G.SendServerMessage = function(p, b) sent34[#sent34 + 1] = tostring(p or "") end
            _G.SendAddonMessage = function(p, b) sent34[#sent34 + 1] = tostring(p or "") end

            -- 40.34a: Passive login sync hydrates AttuneAtlasDB and sends ZERO packets when native client already synced
            _G.AttuneAtlasRealmOK = true
            _G.ATC_StatsLoaded = true
            _G.ParagonCore = { hasData = true, RequestData = function() sent34[#sent34 + 1] = "PARAGON" end }
            _G.serverData = { level = 455, expMax = 1000 }
            _G.PRIME_WhereItems = { ib = { [50459] = 1 } }
            AP.forgeMapLoaded = true
            AP.serverAttuneLoaded = true
            AP.serverZonesLoaded = false
            AP.serverZonesLive = nil
            AP.serverSummaryLive = nil
            AP.serverSummary = nil
            AP.serverZones = {}
            AP.serverSync.wh.loaded = false
            AP.serverSync.wb.loaded = false
            AP.serverMilestones = { loaded = false, count = 0, accCount = 0, list = {}, claimable = 0 }
            AP.serverAtz = { loaded = false, on = false, week = 0, cap = 0, titan = 0, tit = {}, byId = {}, lastReqAt = 0 }
            local rn34 = (type(GetRealmName) == "function" and GetRealmName()) or ""
            local pn34 = (type(UnitName) == "function" and UnitName("player")) or ""
            _G.AttuneAtlasDB = {
                zones = { { id = 4812, remain = 12, total = 180, name = "Цитадель Ледяной Короны" } },
                sum = { [rn34 .. "-" .. pn34] = { 1200, 15000, 1400, 900, 1 } },
            }

            AP:RequestServerSync(false, { login = true })
            for _ = 1, 20 do _G._TickAll(0.60) end
            assert(#sent34 == 0, "40.34a1: Passive login sync must send 0 packets when native client already synced! got=" .. table.concat(sent34, ","))
            assert(AP.serverZonesLoaded and AP.serverZones[4812] and AP.serverZones[4812].total == 180,
                "40.34a2: Passive login sync must hydrate AP.serverZones from AttuneAtlasDB with 0 packets!")
            assert(AP.serverSummary and AP.serverSummary.doneBase == 1200 and AP.serverSummary.acc == 1400,
                "40.34a3: Passive login sync must hydrate AP.serverSummary from AttuneAtlasDB with 0 packets!")

            -- 40.34b: StartBackgroundScan(true) autoMode must NEVER call SetHyperlink for uncached items (0 WDB server queries!)
            local tip34 = _G.AttuneParserScanTip
            local oSetHL34 = tip34 and tip34.SetHyperlink
            local oGII34 = _G.GetItemInfo
            local oWarmVer = AttuneParserDB and AttuneParserDB.warmDoneVer
            local hlCalls34 = 0
            if tip34 then
                tip34.SetHyperlink = function(self, lk)
                    hlCalls34 = hlCalls34 + 1
                    if oSetHL34 then return oSetHL34(self, lk) end
                end
            end
            _G.GetItemInfo = function() return nil end
            if AttuneParserDB then AttuneParserDB.warmDoneVer = nil end
            AP:StartBackgroundScan(true)
            for _ = 1, 6 do _G._TickAll(0.35) end
            AP:StopBackgroundScan()
            assert(hlCalls34 == 0, "40.34b: StartBackgroundScan(true) autoMode must NOT fire SetHyperlink WDB queries for uncached items! got=" .. tostring(hlCalls34))
            if tip34 then tip34.SetHyperlink = oSetHL34 end
            _G.GetItemInfo = oGII34
            if AttuneParserDB then AttuneParserDB.warmDoneVer = oWarmVer end

            -- 40.34c: Explicit non-forced RequestServerSync(false) with AttuneAtlasRealmOK skips duplicate ATM/ATZ while fetching ATC_SUMMARY + ATC_ZONES
            sent34 = {}
            _G._TIME = _G._TIME + 20
            AP:RequestServerSync(false)
            for _ = 1, 10 do _G._TickAll(0.60) end
            local sawSum34, sawZones34, sawAtz34, sawAtm34 = false, false, false, false
            for _, p in ipairs(sent34) do
                if p == "ACMSG_ATC_SUMMARY" then sawSum34 = true
                elseif p == "ACMSG_ATC_ZONES" then sawZones34 = true
                elseif p == "ACMSG_ATZ_LIST" then sawAtz34 = true
                elseif p == "ACMSG_ATM_LIST" then sawAtm34 = true end
            end
            assert(sawSum34 and sawZones34 and not sawAtz34 and not sawAtm34,
                "40.34c: Explicit non-forced sync with native AttuneAtlas must fetch ATC_SUMMARY+ATC_ZONES and skip duplicate ATM/ATZ! got=" .. table.concat(sent34, ","))

            -- 40.34d: TalorianTP passive login RequestAllStates(false, { login = true }) sends 0 packets when native TALORIAN/PRIMERET/PEPE already loaded
            if _G.TalorianTP and _G.TalorianTP.serverCtrl then
                local sc34 = _G.TalorianTP.serverCtrl
                local prevTalL, prevRetL, prevPepeL, prevGvL, prevTierL, prevAoeL =
                    sc34.tal.loaded, sc34.ret.loaded, sc34.pepe.loaded, sc34.gv.loaded, sc34.dung.tierLoaded, sc34.dung.aoeLoaded
                sc34.tal.loaded = true
                sc34.ret.loaded = true
                sc34.pepe.loaded = true
                sc34.gv.loaded = false
                sc34.dung.tierLoaded = false
                sc34.dung.aoeLoaded = false
                sent34 = {}
                sc34:RequestAllStates(false, { login = true })
                for _ = 1, 8 do _G._TickAll(0.60) end
                assert(#sent34 == 0, "40.34d: TalorianTP passive login sync must send 0 packets when native states loaded (GoldVault/DungeonLevel lazy on /ttp open)! got=" .. table.concat(sent34, ","))
                sc34.tal.loaded, sc34.ret.loaded, sc34.pepe.loaded, sc34.gv.loaded, sc34.dung.tierLoaded, sc34.dung.aoeLoaded =
                    prevTalL, prevRetL, prevPepeL, prevGvL, prevTierL, prevAoeL
            end

            -- Restore clean state
            _G.SendServerMessage, _G.SendAddonMessage = oSSM34, oSAM34
            _G.AttuneAtlasDB, _G.AttuneAtlasRealmOK = oAtlasDB34, oRealmOK34
            _G.ParagonCore, _G.PRIME_WhereItems, _G.serverData = oPara34, oWH34, oSD34
            _G.ATC_StatsLoaded = prevATCStats
            AP.forgeMapLoaded, AP.serverAttuneLoaded, AP.serverZonesLoaded = prevFM, prevAL, prevZL
            AP.serverZonesLive, AP.serverSummaryLive, AP.serverSummary, AP.serverZones = prevZLv, prevSLv, prevSum, prevZones
            AP.serverAtz, AP.serverMilestones = prevAtz34, prevMs34
        end

        -- 40.35: DB AAW cleanup, zero-GetItemInfo reload, compact itemStats SavedVariables & TTP initial-PEW guard
        do
            -- 40.35a: Compact 1-line itemStats pack/unpack + CompactItemStatsDB pruning & backward compatibility
            local oStats35 = AttuneParserDB.itemStats
            local oCls35 = AttuneParserDB.itemClassMask
            local oFmt35 = AttuneParserDB.itemStatsFmt
            local oItems35 = AP.Data.Items
            local oCache35 = AP._mem.itemMetaCache
            AP._mem.itemMetaCache = {}
            AP.Data.Items = {
                [99501] = "4|4|5|4|264|80|1000|1|8|4812|-1|0|4:100|StatsKnownItem",
                [99502] = "4|4|5|4|251|80|0|0|0|4812|-1|0||NeedsStatsItem",
                [99503] = "4|4|5|3|200|80|0|0|0|4812|-1|0||BrokenStubItem",
            }
            AttuneParserDB.itemStatsFmt = nil
            AttuneParserDB.itemClassMask = {}
            AttuneParserDB.itemStats = {
                -- Redundant (already statsKnown=1 in AP.Data.Items) -> must be pruned while preserving allowCls
                [99501] = { name = "StatsKnownItem", q = 4, ilvl = 264, inv = 5, eqLoc = "INVTYPE_CHEST", allowCls = 2, stats = { [4] = 100 } },
                -- Truly useful live-scanned stats -> must be compacted to 1-line string without redundant name
                [99502] = { name = "NeedsStatsItem", q = 4, ilvl = 251, req = 80, inv = 5, eqLoc = "INVTYPE_CHEST", armor = 900, hp = 0, allowCls = 1, stats = { [4] = 88, [7] = 120 }, clsScanned = true, statsScanned = true },
                -- Broken legacy stub (empty stats + eqLoc=nil + no flags) -> must be pruned
                [99503] = { name = "BrokenStubItem", q = 3, ilvl = 200, stats = {}, hp = 0, armor = 0, allowCls = -1, noAtt = false, resOnly = false, rand = false },
                -- Non-attunable junk not in AP.Data.Items with empty stats -> must be pruned
                [99504] = { name = "Junk", q = 1, ilvl = 1, stats = {}, noAtt = true },
            }
            local kept35, pruned35 = AP.CompactItemStatsDB(false)
            assert(AttuneParserDB.itemStatsFmt == 2, "40.35a1: itemStatsFmt must be 2 after compaction!")
            assert(kept35 == 1 and pruned35 == 3,
                "40.35a2: Expected kept=1, pruned=3! got kept=" .. tostring(kept35) .. ", pruned=" .. tostring(pruned35))
            assert(AttuneParserDB.itemStats[99501] == nil and AttuneParserDB.itemClassMask[99501] == 2,
                "40.35a3: Redundant statsKnown entry must be pruned while preserving allowCls in itemClassMask!")
            assert(type(AttuneParserDB.itemStats[99502]) == "string" and not AttuneParserDB.itemStats[99502]:find("NeedsStatsItem", 1, true),
                "40.35a4: Useful entry must be packed as compact 1-line string omitting duplicate name! got=" .. tostring(AttuneParserDB.itemStats[99502]))
            assert(AttuneParserDB.itemStats[99503] == nil and AttuneParserDB.itemStats[99504] == nil,
                "40.35a5: Broken eqLoc=nil stub and non-DB empty junk must be pruned!")
            local rec99502 = AP.ParseItemRecord(99502)
            assert(rec99502 and rec99502.statsKnown and rec99502.stats[4] == 88 and rec99502.stats[7] == 120 and rec99502.allowCls == 1 and rec99502.armor == 900,
                "40.35a6: ParseItemRecord must seamlessly unpack compact 1-line itemStats string!")

            -- 40.35b: StartBackgroundScan(true) fast-exits with ZERO GetItemInfo calls when warmDoneVer == curVer, and IsStoreCacheBusy checks PrimeCacheWarmer.Busy()
            local oGII35 = _G.GetItemInfo
            local oPCW35 = _G.PrimeCacheWarmer
            local oWV35 = AttuneParserDB.warmDoneVer
            local gii35 = 0
            _G.GetItemInfo = function() gii35 = gii35 + 1; return nil end
            local bi35 = AP.Data and AP.Data.BuildInfo
            AttuneParserDB.warmDoneVer = (bi35 and bi35.items) or AP.VERSION
            local qn35 = AP:StartBackgroundScan(true)
            assert(qn35 == 0 and gii35 == 0,
                "40.35b1: StartBackgroundScan(true) with matching warmDoneVer must return 0 with ZERO GetItemInfo calls! q=" .. tostring(qn35) .. " gii=" .. tostring(gii35))
            _G.PrimeCacheWarmer = { Busy = function() return true end, Running = function() return false end }
            assert(AP:IsStoreCacheBusy() == true, "40.35b2: IsStoreCacheBusy must respect PrimeCacheWarmer.Busy()!")
            _G.PrimeCacheWarmer = oPCW35
            _G.GetItemInfo = oGII35
            AttuneParserDB.warmDoneVer = oWV35

            -- 40.35c: TalorianTP skips duplicate retinue sync on initial PLAYER_ENTERING_WORLD, but schedules on ZONE_CHANGED_NEW_AREA
            if _G.TalorianTP and _G.TalorianTP._comp then
                local comp35 = _G.TalorianTP._comp
                local oInit35 = _G.TalorianTP._didInitialPew
                local oPend35, oFol35 = comp35.retReqPendingAt, comp35.zoneFollowupSyncAt
                _G.TalorianTP._didInitialPew = false
                comp35.retReqPendingAt = 0
                comp35.zoneFollowupSyncAt = 0
                _G._FireEvent("PLAYER_ENTERING_WORLD")
                assert(_G.TalorianTP._didInitialPew == true and (comp35.retReqPendingAt or 0) == 0 and (comp35.zoneFollowupSyncAt or 0) == 0,
                    "40.35c1: Initial PLAYER_ENTERING_WORLD must NOT fire duplicate 0.65s ACMSG_PRIMERET!")
                _G._FireEvent("ZONE_CHANGED_NEW_AREA")
                assert((comp35.retReqPendingAt or 0) > 0 and (comp35.zoneFollowupSyncAt or 0) > 0,
                    "40.35c2: ZONE_CHANGED_NEW_AREA must still schedule retinue sync!")
                _G.TalorianTP._didInitialPew = oInit35
                comp35.retReqPendingAt, comp35.zoneFollowupSyncAt = oPend35, oFol35
            end

            -- Restore clean state from 40.35
            AP.Data.Items = oItems35
            AP._mem.itemMetaCache = oCache35
            AttuneParserDB.itemStats = oStats35
            AttuneParserDB.itemClassMask = oCls35
            AttuneParserDB.itemStatsFmt = oFmt35

            -- 40.36: Zero-freeze minimap open (0 SetHyperlink, 0 GetItemInfo, 0 CustomAttuneItemStatus on bulk GetRecommendations)
            --        + tab-scoped gentle UI sync (no WH_SYNC/WB_CD/duplicate storm on top open)
            do
                local oGII36, oCAIS36, oNA36 = _G.GetItemInfo, _G.CustomAttuneItemStatus, _G.ATC_NoAttune
                local tip36 = _G.AttuneParserScanTip
                local oSH36 = tip36 and tip36.SetHyperlink
                local cGII36, cCAIS36, cNA36, cSH36 = 0, 0, 0, 0
                _G.GetItemInfo = function(q)
                    cGII36 = cGII36 + 1
                    local id = tonumber(q) or 1
                    return "Item " .. id, "|cff0070dd|Hitem:" .. id .. ":0:0:0:0:0:0:0|h[Item]|h|r", 4, 245, 80, "Доспехи", "Латы", 1, "INVTYPE_CHEST", "ic"
                end
                _G.CustomAttuneItemStatus = function() cCAIS36 = cCAIS36 + 1; return 0, false, 0, true end
                _G.ATC_NoAttune = function() cNA36 = cNA36 + 1; return false end
                if tip36 then
                    tip36.SetHyperlink = function() cSH36 = cSH36 + 1 end
                end
                AP:InvalidateCaches(false)
                local recs36 = AP:GetRecommendations({ mode = "new", scope = "hero", onlyInstances = true, excludeGreen = true })
                assert(type(recs36) == "table", "40.36a1: Bulk GetRecommendations must return table!")
                assert(cSH36 == 0 and cGII36 == 0 and cCAIS36 == 0 and cNA36 == 0,
                    string.format("40.36a2: Bulk GetRecommendations must do ZERO SetHyperlink/GetItemInfo/CustomAttuneItemStatus/ATC_NoAttune! got sh=%d gii=%d cais=%d na=%d",
                        cSH36, cGII36, cCAIS36, cNA36))
                -- QueueServerRequest per-opcode cooldown prevents duplicate packets in rapid sequence
                local oGT36 = _G.GetTime
                local fakeNow36 = 5000.0
                _G.GetTime = function() return fakeNow36 end
                local oSSM36 = _G.SendServerMessage
                local sent36 = {}
                _G.SendServerMessage = function(p, b) table.insert(sent36, p) end
                AP.SendPrimeMessage("ACMSG_FORGE_SYNC")
                local dupQueued = AP:QueueServerRequest("ACMSG_FORGE_SYNC", nil, 15)
                assert(dupQueued == false, "40.36b1: QueueServerRequest must skip duplicate ACMSG_FORGE_SYNC within 15s cooldown!")
                fakeNow36 = 5020.0
                local okAfterCd = AP:QueueServerRequest("ACMSG_FORGE_SYNC", nil, 15)
                assert(okAfterCd == true, "40.36b2: QueueServerRequest must allow ACMSG_FORGE_SYNC after 15s cooldown!")
                -- Restore mocks
                _G.SendServerMessage = oSSM36
                _G.GetTime = oGT36
                if tip36 then tip36.SetHyperlink = oSH36 end
                _G.GetItemInfo, _G.CustomAttuneItemStatus, _G.ATC_NoAttune = oGII36, oCAIS36, oNA36
                AP:InvalidateCaches(false)
            end
        end
    end
    ''')

    # 40.35d: Static verification that AttuneParser_Data2.lua has NO AAW world-drop overflow pollution in instance ZoneItems
    d2_txt = open(resolve_addon_path("AttuneParser\\AttuneParser_Data2.lua"), "r", encoding="utf-8").read()
    m1583 = re.search(r"ZI\[1583\]=\{([^}]*)\}", d2_txt)
    m2367 = re.search(r"ZI\[2367\]=\{([^}]*)\}", d2_txt)
    assert m1583 and len(m1583.group(1).split(",")) < 600, (
        f"40.35d1: Zone 1583 (Blackrock Spire) must not be polluted by AAW world drops! count={len(m1583.group(1).split(',')) if m1583 else 0}"
    )
    assert m2367 and len(m2367.group(1).split(",")) < 200, (
        f"40.35d2: Zone 2367 (Old Hillsbrad) must not be polluted by AAW world drops! count={len(m2367.group(1).split(',')) if m2367 else 0}"
    )

    print(f"SUITE 40 FULL MODULE AUDIT REGRESSION: PASSED (include_talorian={include_talorian})")


def scenario_vm(lua51):
    if not lua51:
        vm = lupa.LuaRuntime(unpack_returned_tuples=True)
        vm.execute(WOW_SHIM)
        return vm

    from lupa.lua51 import LuaRuntime

    vm = LuaRuntime(unpack_returned_tuples=True)
    vm.execute("table.unpack = unpack; load = loadstring")
    vm.globals().bit = vm.table_from({
        "band": lambda a, b: int(a) & int(b),
        "bor": lambda a, b: int(a) | int(b),
        "bxor": lambda a, b: int(a) ^ int(b),
        "lshift": lambda a, n: int(a) << int(n),
        "rshift": lambda a, n: int(a) >> int(n),
    })
    vm.execute(WOW_SHIM.replace(SHIM_BITS, ""))
    return vm


def check_partial_reload(include_talorian, lua51):
    """Circle sees new TOC entries on /reload, but cannot open new files until restart."""
    additions = {"DataAtlas", "DataGains", "DataRun", "Gains", "Rules", "Run"}
    files = ap_toc_rels() + (ttp_toc_rels() if include_talorian else [])
    for missing in [additions] + [{module} for module in sorted(additions)]:
        vm = scenario_vm(lua51)
        vm.execute('messages = {}; function print(s) table.insert(messages, s) end')
        skip = {f"AttuneParser\\AttuneParser_{module}.lua" for module in missing}
        assert skip.issubset(files)
        for rel in files:
            if rel not in skip:
                with open(resolve_addon_path(rel), encoding="utf-8-sig") as src:
                    vm.execute(src.read(), name="@" + rel)
        vm.execute("""
            _FireEvent("ADDON_LOADED", "AttuneParser")
            _FireEvent("ADDON_LOADED", "TalorianTP")
            _FireEvent("PLAYER_LOGIN")
            assert(not AttuneParser and not TalorianTP)
            assert(#messages == 1 and messages[1]:find("Полностью закройте игру", 1, true))
        """)


    # A stale generated module may exist even though every TOC entry loads.
    before_core = ["Data.sourceRevision", "Data.zoneRevision", "Data.gainRevision",
                   "Data.runRevision", "GAINS_API", "Rules.Eras", "Rules.EraID"]
    for field in before_core:
        vm = scenario_vm(lua51)
        vm.execute("function print() end")
        for rel in files:
            if rel == r"AttuneParser\AttuneParser.lua":
                vm.execute("AttuneParser." + field + "=nil")
            with open(resolve_addon_path(rel), encoding="utf-8-sig") as src:
                vm.execute(src.read(), name="@" + rel)
        vm.execute("assert(not AttuneParser and not TalorianTP)")

    for module in ("ServerSync", "ItemBank", "Valdris", "UI"):
        vm = scenario_vm(lua51)
        vm.execute("function print() end")
        for rel in files:
            if rel != f"AttuneParser\\AttuneParser_{module}.lua":
                with open(resolve_addon_path(rel), encoding="utf-8-sig") as src:
                    vm.execute(src.read(), name="@" + rel)
        vm.execute("""
            _FireEvent("ADDON_LOADED", "AttuneParser")
            _FireEvent("PLAYER_LOGIN")
            assert(not AttuneParser.TTP_API and not TalorianTP)
            assert(not AttuneParser.SendPrimeMessage("ACMSG_IB_TAKE","1"))
            assert(not AttuneParser.SendServerWhisp("ACMSG_PETLOOT","junkgo:0"))
        """)

    # Even if the caller is stale, only the native UI owns paid batch commands.
    vm = scenario_vm(lua51)
    for rel in files:
        with open(resolve_addon_path(rel), encoding="utf-8-sig") as src:
            vm.execute(src.read(), name="@" + rel)
    vm.execute("""
        local ap=AttuneParser
        assert(ap.TTP_API==2)
        assert(not ap.SendPrimeMessage("ACMSG_IPROG_ALL","1:2"))
        assert(not ap.SendServerWhisp("ACMSG_SFORGE_APPLY","0 1 2"))
        if TalorianTP then TalorianTP.serverCtrl.presetAPI=nil end
        assert(not ap.SendPrimeMessage("ACMSG_PERK_DEACTIVATE","101"))
        assert(#_SENT_SRV==0 and #_SENT_ADDON==0)
    """)

    # An interrupted upgrade can leave earlier Rules and Run modules in place.
    vm = scenario_vm(lua51)
    vm.execute('messages = {}; function print(s) table.insert(messages, s) end')
    for rel in files:
        if rel == r"AttuneParser\AttuneParser_UI.lua":
            vm.execute("AttuneParser.Rules.ForgeChanceBand=nil; AttuneParser.Run.RefreshTooltip=nil")
        with open(resolve_addon_path(rel), encoding="utf-8-sig") as src:
            vm.execute(src.read(), name="@" + rel)
    vm.execute("""
        local ap=AttuneParser
        assert(not ap.lootForgeEnabled and not ap:GetLootForgeHint(4))
        assert(#messages==1 and messages[1]:find("обновите все файлы",1,true))
        ap:EnsureSettings()
        ap.serverAttuneLoaded=true
        ap:SetSetting("topMode","run")
        ap:SetSetting("onlyUnlocked",false)
        ap:OpenUI("top")
        local row=AttuneParserFrame.tabPanels.top.rows[1]
        assert(row._rowData.zone.run)
        row:GetScript("OnEnter")(row)
        assert(GameTooltip:GetOwner()==row)
    """)


def run_lua_scenarios(suite, filename, include_talorian, lua51=False):
    """Run each scenario with fresh timers, caches and real TOC order."""
    rels = ap_toc_rels() + (ttp_toc_rels() if include_talorian else [])
    sources = {}
    for rel in rels:
        with open(resolve_addon_path(rel), encoding="utf-8-sig") as src:
            sources[rel] = src.read()
    with open(os.path.join(os.path.dirname(__file__), filename), encoding="utf-8") as src:
        scenarios = src.read()

    def load_cases():
        vm = scenario_vm(lua51)
        for rel, source in sources.items():
            vm.execute(source, name="@" + rel)
        return vm.execute(scenarios, name="@" + filename)

    cases = load_cases()
    names = sorted(cases.keys())
    assert names and (not include_talorian or any(name.startswith("tp_") for name in names))
    for i, name in enumerate(names):
        if i:
            cases = load_cases()
        try:
            cases[name]()
        except Exception as exc:
            raise AssertionError(f"{suite}.{name}: {exc}") from exc
        print(f"PASS {suite}.{name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--talorian-dir", default=None)
    parser.add_argument("--lua51", action="store_true", help="Run isolated TOC scenarios (41-48) on Lua 5.1")
    parser.add_argument("--suites", default=None, help="Comma-separated suite IDs or tags (e.g. 32,35,39 or valdris,auction,ui,talorian)")
    parser.add_argument("--quiet", action="store_true", help="Print single-line summary on success (full error on failure)")
    parser.add_argument("--json-summary", default=None, help="Write structured JSON test summary to path")
    args = parser.parse_args()
    if args.talorian_dir:
        TALORIAN_DIR = args.talorian_dir

    has_talorian = os.path.isfile(os.path.join(TALORIAN_DIR, "TalorianTP.lua"))
    mode_label = "integrated" if has_talorian else "standalone"

    if has_talorian:
        registry = [
            ("1-21", {"core", "serversync", "itembank", "valdris", "talorian", "serverhub", "analysis"}, lambda: run_tests()),
            ("22-25", {"core", "serversync", "talorian", "analysis"}, lambda: run_real_full_integrated_tests()),
            ("26", {"ui", "skin", "talorian"}, lambda: run_ui_overhaul_tests(include_talorian=True)),
            ("27", {"ui", "core", "talorian", "analysis"}, lambda: run_search_and_instance_explorer_tests(include_talorian=True)),
            ("28", {"serversync", "ui"}, lambda: run_world_boss_portraits_and_timers_tests()),
            ("29", {"ui", "skin", "talorian"}, lambda: run_prime_clarity_ui_tests(include_talorian=True)),
            ("30", {"ui", "skin", "talorian"}, lambda: run_full_ui_harmonization_tests(include_talorian=True)),
            ("31", {"core", "serversync", "talorian", "serverhub"}, lambda: run_audit_bugfixes_and_server_perf_tests(include_talorian=True)),
            ("32", {"auction", "integrations"}, lambda: run_suite_32_auction_autobuy()),
            ("33", {"ui", "talorian", "serverhub"}, lambda: run_suite_33_version_check_and_github(include_talorian=True)),
            ("34", {"talorian", "morkel", "core", "serverhub"}, lambda: run_suite_34_companions_morkel_xp(include_talorian=True)),
            ("35", {"valdris", "auction"}, lambda: run_suite_35_valdris_refund_and_ah_suffixes()),
            ("36", {"itembank", "valdris"}, lambda: run_suite_36_ibput_refund_and_valdris_perf()),
            ("37", {"itembank", "valdris", "talorian", "serverhub"}, lambda: run_suite_37_autoequip_order_combat_and_perf(include_talorian=True)),
            ("38", {"core", "ui", "auction", "itembank", "valdris", "morkel", "talorian", "serverhub"}, lambda: run_suite_38_final_audit_bugfixes(include_talorian=True)),
            ("39", {"core", "ui", "auction", "serversync", "itembank", "valdris", "morkel", "talorian", "serverhub", "analysis"}, lambda: run_suite_39_post_release_audit_tests(include_talorian=True)),
            ("40", {"core", "ui", "skin", "integrations", "serversync", "itembank", "valdris", "talorian", "analysis"}, lambda: run_suite_40_full_module_audit_tests(include_talorian=True)),
            ("41", {"core", "ui", "auction", "serversync", "talorian", "serverhub", "analysis"}, lambda: run_lua_scenarios(41, "server_requests.lua", True, args.lua51)),
            ("42", {"core", "ui", "timers", "talorian", "serverhub", "analysis"}, lambda: run_lua_scenarios(42, "timers.lua", True, args.lua51)),
            ("43", {"core", "ui", "cache", "content", "talorian", "serverhub", "analysis"}, lambda: run_lua_scenarios(43, "cache_and_content.lua", True, args.lua51)),
            ("44", {"valdris", "itembank", "serversync", "talorian"}, lambda: run_lua_scenarios(44, "valdris.lua", True, args.lua51)),
            ("45", {"core", "ui", "analysis", "gains"}, lambda: run_lua_scenarios(45, "hardmode_gains.lua", True, args.lua51)),
            ("46", {"core", "rules", "serverhub"}, lambda: run_lua_scenarios(46, "hardmode_rules.lua", True, args.lua51)),
            ("47", {"operations"}, lambda: run_lua_scenarios(47, "hardmode_operations.lua", True, args.lua51)),
            ("48", {"protocol", "rules", "serverhub"}, lambda: run_lua_scenarios(48, "hardmode_protocol.lua", True, args.lua51)),
        ]
    else:
        if not args.quiet:
            print("TalorianTP not found at", TALORIAN_DIR, "-> running standalone AttuneParser suites only")
        registry = [
            ("scope", {"core", "ui", "skin", "integrations", "auction", "serversync", "itembank", "valdris", "morkel"}, lambda: check_lua51_scopes(include_talorian=False)),
            ("21s", {"integrations", "serversync", "itembank", "valdris"}, lambda: run_standalone_integrations_tests()),
            ("core", {"core", "ui", "skin"}, lambda: run_real_attune_parser_core_tests()),
            ("26", {"ui", "skin"}, lambda: run_ui_overhaul_tests(include_talorian=False)),
            ("27", {"ui", "core"}, lambda: run_search_and_instance_explorer_tests(include_talorian=False)),
            ("28", {"serversync", "ui"}, lambda: run_world_boss_portraits_and_timers_tests()),
            ("29", {"ui", "skin"}, lambda: run_prime_clarity_ui_tests(include_talorian=False)),
            ("30", {"ui", "skin"}, lambda: run_full_ui_harmonization_tests(include_talorian=False)),
            ("31", {"core", "serversync"}, lambda: run_audit_bugfixes_and_server_perf_tests(include_talorian=False)),
            ("32", {"auction", "integrations"}, lambda: run_suite_32_auction_autobuy()),
            ("33", {"ui"}, lambda: run_suite_33_version_check_and_github(include_talorian=False)),
            ("34", {"morkel", "core"}, lambda: run_suite_34_companions_morkel_xp(include_talorian=False)),
            ("35", {"valdris", "auction"}, lambda: run_suite_35_valdris_refund_and_ah_suffixes()),
            ("36", {"itembank", "valdris"}, lambda: run_suite_36_ibput_refund_and_valdris_perf()),
            ("37", {"itembank", "valdris"}, lambda: run_suite_37_autoequip_order_combat_and_perf(include_talorian=False)),
            ("38", {"core", "ui", "auction", "itembank", "valdris", "morkel"}, lambda: run_suite_38_final_audit_bugfixes(include_talorian=False)),
            ("39", {"core", "ui", "auction", "serversync", "itembank", "valdris", "morkel"}, lambda: run_suite_39_post_release_audit_tests(include_talorian=False)),
            ("40", {"core", "ui", "skin", "integrations", "serversync", "itembank", "valdris"}, lambda: run_suite_40_full_module_audit_tests(include_talorian=False)),
            ("41", {"core", "ui", "auction", "serversync"}, lambda: run_lua_scenarios(41, "server_requests.lua", False, args.lua51)),
            ("42", {"core", "ui", "timers"}, lambda: run_lua_scenarios(42, "timers.lua", False, args.lua51)),
            ("43", {"core", "ui", "cache", "content"}, lambda: run_lua_scenarios(43, "cache_and_content.lua", False, args.lua51)),
            ("44", {"valdris", "itembank", "serversync"}, lambda: run_lua_scenarios(44, "valdris.lua", False, args.lua51)),
            ("45", {"core", "ui", "analysis", "gains"}, lambda: run_lua_scenarios(45, "hardmode_gains.lua", False, args.lua51)),
            ("46", {"core", "rules", "serverhub"}, lambda: run_lua_scenarios(46, "hardmode_rules.lua", False, args.lua51)),
            ("47", {"operations"}, lambda: run_lua_scenarios(47, "hardmode_operations.lua", False, args.lua51)),
            ("48", {"protocol", "rules", "serverhub"}, lambda: run_lua_scenarios(48, "hardmode_protocol.lua", False, args.lua51)),
        ]

    registry.append(("49", {"core", "reload"}, lambda: check_partial_reload(has_talorian, args.lua51)))

    if args.lua51:
        mode_label += "/Lua 5.1"
        registry = [entry for entry in registry if entry[0] in {str(n) for n in range(41,50)}]

    if args.suites and args.suites.strip().lower() != "all":
        want = {tok.strip().lower() for tok in args.suites.split(",") if tok.strip()}
        selected = [(sid, tags, fn) for sid, tags, fn in registry if sid.lower() in want or (tags & want)]
        if not selected:
            raise SystemExit(f"No suites matched --suites={args.suites!r}")
    else:
        selected = registry

    t0 = time.perf_counter()
    passed = []
    summary = {
        "ok": False,
        "mode": mode_label,
        "filter": args.suites or "all",
        "selected": [sid for sid, _, _ in selected],
        "passed": [],
        "failed_suite": None,
        "elapsed_sec": 0.0,
        "error": None,
    }
    try:
        for sid, _, fn in selected:
            if args.quiet:
                buf = io.StringIO()
                with contextlib.redirect_stdout(buf):
                    fn()
            else:
                fn()
            passed.append(sid)
        summary["ok"] = True
        summary["passed"] = passed
        summary["elapsed_sec"] = round(time.perf_counter() - t0, 2)
        if args.quiet:
            print(f"HARDMODE_OK ({mode_label}): {len(passed)}/{len(selected)} runners passed [{','.join(passed)}] in {summary['elapsed_sec']}s")
    except Exception as exc:
        summary["passed"] = passed
        summary["failed_suite"] = selected[len(passed)][0] if len(passed) < len(selected) else "unknown"
        summary["elapsed_sec"] = round(time.perf_counter() - t0, 2)
        summary["error"] = f"{type(exc).__name__}: {exc}"
        if args.json_summary:
            with open(args.json_summary, "w", encoding="utf-8") as fh:
                json.dump(summary, fh, ensure_ascii=False, indent=2)
        raise
    if args.json_summary:
        with open(args.json_summary, "w", encoding="utf-8") as fh:
            json.dump(summary, fh, ensure_ascii=False, indent=2)
