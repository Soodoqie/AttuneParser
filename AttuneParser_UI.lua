-- AttuneParser_UI.lua - Самодостаточный интерфейс AttuneParser в стиле WoW Prime,
-- кнопка миникарты, интеграция с PrimeHub и окно настроек.
local AP = rawget(_G, "AttuneParser")
if not AP then return end

---------------------------------------------------------------------------
-- 1. Фирменный скин WoW Prime (AtlasTexture.blp + бронзовый fallback)
---------------------------------------------------------------------------
local PS = {}
AP.Skin = PS

do
    local ATLAS_FILE = "Interface\\Peark\\AtlasTexture.blp"
    local WHITE = "Interface\\Buttons\\WHITE8X8"
    local PRIME_TEX_DIR = "Interface\\AddOns\\PrimeHub\\tex\\"
    local PBG_TEX_DIR = "Interface\\AddOns\\PrimeBG\\tex\\"
    local PRIME_FONT_DIR = "Interface\\AddOns\\PrimeHub\\fonts\\"
    local FONT_ROLES = {
        H = PRIME_FONT_DIR .. "Philosopher-Bold.ttf",
        B = PRIME_FONT_DIR .. "PT_Sans-Narrow-Web-Bold.ttf",
        R = PRIME_FONT_DIR .. "PT_Sans-Narrow-Web-Regular.ttf",
    }
    local CAP = 22
    local ATLAS = {
        WINDOW    = {    0,   0, 1366, 1024 },
        CLOSE     = { 1385,  16, 1428,   59 },
        BTN_GREEN = { 1382,  82, 1608,  129 },
        BTN_DARK  = { 1382, 141, 1608,  190 },
        BTN_RED   = { 1383, 347, 1650,  403 },
        BTN_GRAY  = { 1385, 433, 1650,  487 },
    }
    local KIND_KEY = {
        green = "BTN_GREEN",
        dark  = "BTN_DARK",
        red   = "BTN_RED",
        gray  = "BTN_GRAY",
        gold  = "BTN_DARK",
    }
    local FALLBACK_BG = {
        green = { 0.10, 0.30, 0.14, 0.92, 0.25, 0.72, 0.34, 0.72 },
        dark  = { 0.09, 0.09, 0.11, 0.92, 0.46, 0.38, 0.22, 0.48 },
        red   = { 0.34, 0.10, 0.10, 0.92, 0.72, 0.26, 0.24, 0.78 },
        gray  = { 0.14, 0.14, 0.16, 0.85, 0.35, 0.32, 0.28, 0.38 },
        gold  = { 0.22, 0.17, 0.08, 0.94, 0.90, 0.74, 0.32, 0.62 },
    }
    local hasAtlas = nil
    local primeTexCache = {}
    local pbgTexCache = {}

    local function ProbeTex(dir, rel, cache)
        if not rel or rel == "" then return false end
        if cache[rel] ~= nil then return cache[rel] end
        local ok = false
        if UIParent and UIParent.CreateTexture then
            local probe = UIParent:CreateTexture(nil, "BACKGROUND")
            if probe and probe.SetTexture then
                local setOk = probe:SetTexture(dir .. rel)
                ok = (setOk and probe.GetTexture and probe:GetTexture() ~= nil) and true or false
                probe:SetTexture(nil)
            end
            if probe and probe.Hide then probe:Hide() end
        end
        cache[rel] = ok
        return ok
    end
    function PS.CheckPrimeTex(rel) return ProbeTex(PRIME_TEX_DIR, rel, primeTexCache) end
    function PS.CheckPbgTex(rel) return ProbeTex(PBG_TEX_DIR, rel, pbgTexCache) end
    function PS.PrimeTex(rel, fallback)
        if PS.CheckPrimeTex(rel) then return PRIME_TEX_DIR .. rel end
        return fallback
    end
    function PS.PbgTex(rel, fallback)
        if PS.CheckPbgTex(rel) then return PBG_TEX_DIR .. rel end
        return fallback
    end

    local function CheckAtlas()
        if hasAtlas ~= nil then return hasAtlas end
        local probe = UIParent:CreateTexture(nil, "BACKGROUND")
        local ok = probe:SetTexture(ATLAS_FILE)
        hasAtlas = (ok and probe:GetTexture() ~= nil) and true or false
        probe:SetTexture(nil)
        probe:Hide()
        return hasAtlas
    end
    local function SetAtlasUV(tex, r, u0, u1)
        local l, rt = r[1], r[3]
        if u0 then
            local span = rt - l
            rt = l + span * (u1 or 1)
            l = l + span * u0
        end
        tex:SetTexture(ATLAS_FILE)
        tex:SetTexCoord(l / 2048, rt / 2048, r[2] / 1024, r[4] / 1024)
    end

    function PS.ApplyFont(fs, role, sz)
        if not fs or not PS.CheckPrimeTex("bg_scene") then return end
        local fPath = FONT_ROLES[role or "R"] or FONT_ROLES.R
        if fs.SetFont then
            pcall(fs.SetFont, fs, fPath, sz or 12)
        end
        if fs.SetShadowColor then fs:SetShadowColor(0, 0, 0, 0.90) end
        if fs.SetShadowOffset then fs:SetShadowOffset(1, -1) end
    end

    function PS.MakeSlice3(parent, path, layer, h, capU)
        local u = capU or 0.25
        local l = parent:CreateTexture(nil, layer or "BACKGROUND")
        local m = parent:CreateTexture(nil, layer or "BACKGROUND")
        local r = parent:CreateTexture(nil, layer or "BACKGROUND")
        l:SetTexCoord(0, u, 0, 1)
        m:SetTexCoord(u, 1 - u, 0, 1)
        r:SetTexCoord(1 - u, 1, 0, 1)
        if path then
            l:SetTexture(path); m:SetTexture(path); r:SetTexture(path)
        end
        local s = { l = l, m = m, r = r, _h = h or 24 }
        function s:Layout(w, nh)
            local pw = (w and w > 1 and w) or (parent.GetWidth and parent:GetWidth()) or 80
            local ph = (nh and nh > 1 and nh) or (parent.GetHeight and parent:GetHeight()) or self._h
            local endW = math.min(math.floor(pw * 0.36), math.max(8, math.floor(ph * 0.90)))
            l:ClearAllPoints(); l:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0); l:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0); l:SetWidth(endW)
            r:ClearAllPoints(); r:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0); r:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0); r:SetWidth(endW)
            m:ClearAllPoints(); m:SetPoint("TOPLEFT", l, "TOPRIGHT", 0, 0); m:SetPoint("BOTTOMRIGHT", r, "BOTTOMLEFT", 0, 0)
        end
        function s:SetTexture(p) l:SetTexture(p); m:SetTexture(p); r:SetTexture(p) end
        function s:SetAlpha(a) l:SetAlpha(a); m:SetAlpha(a); r:SetAlpha(a) end
        function s:SetVertexColor(a, b, c, d)
            if d ~= nil then
                l:SetVertexColor(a, b, c, d); m:SetVertexColor(a, b, c, d); r:SetVertexColor(a, b, c, d)
            else
                l:SetVertexColor(a, b, c); m:SetVertexColor(a, b, c); r:SetVertexColor(a, b, c)
            end
        end
        function s:SetBlendMode(bm) l:SetBlendMode(bm); m:SetBlendMode(bm); r:SetBlendMode(bm) end
        function s:Show() l:Show(); m:Show(); r:Show() end
        function s:Hide() l:Hide(); m:Hide(); r:Hide() end
        s:Layout(nil, h)
        if parent.HookScript then
            parent:HookScript("OnSizeChanged", function(self, nw, nh) s:Layout(nw, nh) end)
        end
        return s
    end

    function PS.ApplyWindow(f, headerH)
        if not f then return end
        if PS.CheckPrimeTex("bg_scene") then
            f:SetBackdrop(nil)
            if not f._psBg then
                local bg = f:CreateTexture(nil, "BACKGROUND")
                bg:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -2)
                bg:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
                bg:SetTexture(PRIME_TEX_DIR .. "bg_scene")
                bg:SetTexCoord(0.02, 0.98, 0.14, 0.98)
                bg:SetVertexColor(0.45, 0.43, 0.41)
                f._psBg = bg

                local hd = f:CreateTexture(nil, "BORDER")
                hd:SetPoint("TOPLEFT", f, "TOPLEFT", 3, -3)
                hd:SetPoint("TOPRIGHT", f, "TOPRIGHT", -3, -3)
                hd:SetHeight(headerH or 46)
                hd:SetTexture(0.035, 0.03, 0.04, 0.88)
                f._psHeadBg = hd

                local hl = f:CreateTexture(nil, "ARTWORK")
                hl:SetPoint("TOPLEFT", hd, "BOTTOMLEFT", 4, 0)
                hl:SetPoint("TOPRIGHT", hd, "BOTTOMRIGHT", -4, 0)
                hl:SetHeight(1)
                hl:SetTexture(0.85, 0.66, 0.26, 0.68)
                f._psHeadLine = hl

                local rim = CreateFrame("Frame", nil, f)
                rim:SetAllPoints(f)
                rim:SetFrameLevel(((f.GetFrameLevel and f:GetFrameLevel()) or 1) + 14)
                rim:SetBackdrop({ edgeFile = WHITE, edgeSize = 1 })
                rim:SetBackdropBorderColor(0.66, 0.52, 0.24, 0.78)
                local inRim = CreateFrame("Frame", nil, rim)
                inRim:SetPoint("TOPLEFT", rim, "TOPLEFT", 4, -4)
                inRim:SetPoint("BOTTOMRIGHT", rim, "BOTTOMRIGHT", -4, 4)
                inRim:SetBackdrop({ edgeFile = WHITE, edgeSize = 1 })
                inRim:SetBackdropBorderColor(0.50, 0.40, 0.20, 0.26)
                f._psRim = rim
            end
        elseif CheckAtlas() then
            f:SetBackdrop(nil)
            if not f._psBg then
                local bg = f:CreateTexture(nil, "BACKGROUND")
                bg:SetAllPoints(f)
                SetAtlasUV(bg, ATLAS.WINDOW)
                f._psBg = bg
            end
        else
            f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1, insets = { left = 1, right = 1, top = 1, bottom = 1 } })
            f:SetBackdropColor(0.07, 0.07, 0.09, 0.96)
            f:SetBackdropBorderColor(0.60, 0.48, 0.26, 0.85)
        end
    end
    function PS.StyleBox(f, aBg, goldBorder)
        if not f then return end
        local alphaBg = aBg or 0.56
        f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        f:SetBackdropColor(0.025, 0.030, 0.042, alphaBg)
        if goldBorder then
            f:SetBackdropBorderColor(0.84, 0.68, 0.30, 0.32)
        else
            f:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.13)
        end
        if alphaBg >= 0.25 and PS.CheckPrimeTex("panel") and not f._psPanel then
            local p = f:CreateTexture(nil, "BACKGROUND")
            p:SetPoint("TOPLEFT", 1, -1)
            p:SetPoint("BOTTOMRIGHT", -1, 1)
            p:SetTexture(PRIME_TEX_DIR .. "panel")
            p:SetAlpha(math.min(0.68, alphaBg))
            f._psPanel = p
        end
    end
    function PS.StyleClose(btn, sz)
        if not btn then return end
        btn:SetSize(sz or 26, sz or 26)
        local function hideText()
            for _, rg in ipairs({ btn:GetRegions() }) do
                if rg.GetObjectType and rg:GetObjectType() == "FontString" then rg:Hide() end
            end
            if btn._psFallbackTxt then btn._psFallbackTxt:Hide() end
        end
        if PS.CheckPrimeTex("btn_close") then
            btn:SetBackdrop(nil)
            hideText()
            if not btn._psTex then
                local t = btn:CreateTexture(nil, "ARTWORK")
                t:SetAllPoints(btn)
                t:SetTexture(PRIME_TEX_DIR .. "btn_close")
                btn._psTex = t
                local hl = btn:CreateTexture(nil, "HIGHLIGHT")
                hl:SetAllPoints(btn)
                hl:SetBlendMode("ADD")
                hl:SetAlpha(0.85)
                hl:SetTexture(PS.PrimeTex("btn_close_hover", PRIME_TEX_DIR .. "btn_close"))
                btn:SetHighlightTexture(hl)
                local dn = btn:CreateTexture(nil, "OVERLAY")
                dn:SetAllPoints(btn)
                dn:SetTexture(PS.PrimeTex("btn_close_down", PRIME_TEX_DIR .. "btn_close"))
                dn:Hide()
                btn._psDownTex = dn
                btn:HookScript("OnMouseDown", function(self) if self._psDownTex then self._psDownTex:Show() end end)
                btn:HookScript("OnMouseUp", function(self) if self._psDownTex then self._psDownTex:Hide() end end)
            end
        elseif CheckAtlas() then
            btn:SetBackdrop(nil)
            hideText()
            if not btn._psTex then
                local t = btn:CreateTexture(nil, "ARTWORK")
                t:SetAllPoints(btn)
                SetAtlasUV(t, ATLAS.CLOSE)
                btn._psTex = t
                local hl = btn:CreateTexture(nil, "HIGHLIGHT")
                hl:SetAllPoints(btn)
                hl:SetBlendMode("ADD")
                hl:SetAlpha(0.45)
                SetAtlasUV(hl, ATLAS.CLOSE)
                btn:SetHighlightTexture(hl)
                btn:HookScript("OnMouseDown", function(self) self._psTex:SetVertexColor(0.75, 0.75, 0.75) end)
                btn:HookScript("OnMouseUp", function(self) self._psTex:SetVertexColor(1, 1, 1) end)
            end
        else
            btn:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
            btn:SetBackdropColor(0.36, 0.11, 0.11, 0.94)
            btn:SetBackdropBorderColor(0.68, 0.50, 0.24, 0.85)
            local hasFs = false
            for _, rg in ipairs({ btn:GetRegions() }) do
                if rg.GetObjectType and rg:GetObjectType() == "FontString" then
                    hasFs = true
                    rg:Show()
                end
            end
            if not hasFs then
                local xfs = btn._psFallbackTxt
                if not xfs then
                    xfs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                    xfs:SetPoint("CENTER", 0, 0)
                    xfs:SetText("X")
                    xfs:SetTextColor(1, 0.85, 0.6)
                    btn._psFallbackTxt = xfs
                end
                xfs:Show()
            end
        end
    end
    function PS.PaintBtn(b, kind, tint)
        if not b then return end
        kind = kind or b._psKind or "dark"
        b._psKind = kind
        if b._psP3 then
            local useTab = b._psIsTab and PS.CheckPbgTex("tab_dark")
            local pfx = useTab and (PBG_TEX_DIR .. "tab_dark") or (PRIME_TEX_DIR .. (kind == "red" and "btn_red" or "btn_dark"))
            b._psP3:SetTexture(pfx)
            if b._psP3Hov then
                local hp = useTab and (PBG_TEX_DIR .. (PS.CheckPbgTex("tab_dark_hover") and "tab_dark_hover" or "tab_dark"))
                    or PS.PrimeTex(kind == "red" and "btn_red_hover" or "btn_dark_hover", pfx)
                b._psP3Hov:SetTexture(hp)
            end
            if b._psP3Down then
                local dp = useTab and pfx or PS.PrimeTex(kind == "red" and "btn_red_down" or "btn_dark_down", pfx)
                b._psP3Down:SetTexture(dp)
            end
            if tint then
                b._psP3:SetVertexColor(tint[1], tint[2], tint[3])
            elseif b._psIsTab then
                if kind == "gold" then
                    b._psP3:SetVertexColor(0.86, 0.74, 0.48)
                elseif kind == "green" then
                    b._psP3:SetVertexColor(0.42, 0.88, 0.52)
                else
                    b._psP3:SetVertexColor(0.56, 0.58, 0.65)
                end
            elseif b._psIsPill then
                if kind == "gold" then
                    b._psP3:SetVertexColor(0.90, 0.78, 0.48)
                    b._psP3:SetAlpha(0.86)
                elseif kind == "green" then
                    b._psP3:SetVertexColor(0.42, 0.88, 0.52)
                    b._psP3:SetAlpha(0.86)
                elseif kind == "gray" then
                    b._psP3:SetVertexColor(0.48, 0.50, 0.56)
                    b._psP3:SetAlpha(0.62)
                else
                    b._psP3:SetVertexColor(0.60, 0.64, 0.72)
                    b._psP3:SetAlpha(0.68)
                end
            elseif kind == "green" then
                b._psP3:SetVertexColor(0.46, 0.98, 0.56)
            elseif kind == "gray" then
                b._psP3:SetVertexColor(0.55, 0.55, 0.58)
            elseif kind == "gold" then
                b._psP3:SetVertexColor(1.10, 0.92, 0.60)
            else
                b._psP3:SetVertexColor(0.96, 0.96, 0.98)
            end
            if not b._psIsPill then b._psP3:SetAlpha(1.0) end
        elseif b._psSlices then
            local r = ATLAS[KIND_KEY[kind] or "BTN_DARK"]
            local u = CAP / (r[3] - r[1])
            SetAtlasUV(b._psSlices[1], r, 0, u)
            SetAtlasUV(b._psSlices[2], r, u, 1 - u)
            SetAtlasUV(b._psSlices[3], r, 1 - u, 1)
            for i = 1, 3 do
                if tint then
                    b._psSlices[i]:SetVertexColor(tint[1], tint[2], tint[3])
                elseif kind == "gold" then
                    b._psSlices[i]:SetVertexColor(1.12, 0.96, 0.72)
                else
                    b._psSlices[i]:SetVertexColor(0.92, 0.92, 0.95)
                end
            end
        else
            local fb = FALLBACK_BG[kind] or FALLBACK_BG.dark
            b:SetBackdropColor(fb[1], fb[2], fb[3], fb[4])
            b:SetBackdropBorderColor(fb[5], fb[6], fb[7], math.min(0.62, fb[8] or 0.5))
        end
        if b._psGoldWash then
            if kind == "gold" then b._psGoldWash:Show() else b._psGoldWash:Hide() end
        end
        if b._psGoldLine then
            if kind == "gold" then b._psGoldLine:Show() else b._psGoldLine:Hide() end
        end
        if b._psGoldRing then
            if kind == "gold" and not b._psP3 then b._psGoldRing:Show() else b._psGoldRing:Hide() end
        end
    end
    function PS.StyleBtn(b, kind)
        if not b then return end
        local h = (b.GetHeight and b:GetHeight()) or 24
        if not h or h < 1 then h = 24 end
        if PS.CheckPrimeTex("btn_dark") then
            b:SetBackdrop(nil)
            if not b._psP3 then
                local useTab = b._psIsTab and PS.CheckPbgTex("tab_dark")
                local baseTex = useTab and (PBG_TEX_DIR .. "tab_dark") or (PRIME_TEX_DIR .. (kind == "red" and "btn_red" or "btn_dark"))
                local hovTex = useTab and (PBG_TEX_DIR .. (PS.CheckPbgTex("tab_dark_hover") and "tab_dark_hover" or "tab_dark"))
                    or PS.PrimeTex(kind == "red" and "btn_red_hover" or "btn_dark_hover", baseTex)
                local dnTex = useTab and baseTex or PS.PrimeTex(kind == "red" and "btn_red_down" or "btn_dark_down", baseTex)
                b._psP3 = PS.MakeSlice3(b, baseTex, "BACKGROUND", h, 0.25)
                b._psP3Hov = PS.MakeSlice3(b, hovTex, "HIGHLIGHT", h, 0.25)
                b._psP3Hov:SetAlpha(0.75)
                b._psP3Down = PS.MakeSlice3(b, dnTex, "BORDER", h, 0.25)
                b._psP3Down:Hide()
                if b.HookScript then
                    b:HookScript("OnMouseDown", function(self) if self._psP3Down then self._psP3Down:Show() end end)
                    b:HookScript("OnMouseUp", function(self) if self._psP3Down then self._psP3Down:Hide() end end)
                    b:HookScript("OnHide", function(self) if self._psP3Down then self._psP3Down:Hide() end end)
                end
            end
        elseif CheckAtlas() then
            b:SetBackdrop(nil)
            local r = ATLAS[KIND_KEY[kind or "dark"] or "BTN_DARK"]
            local cap = math.floor(CAP * h / (r[4] - r[2]) + 0.5)
            if cap < 4 then cap = 4 end
            if not b._psSlices then
                local sl = {}
                for i = 1, 3 do sl[i] = b:CreateTexture(nil, "BACKGROUND") end
                sl[1]:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
                sl[1]:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
                sl[1]:SetWidth(cap)
                sl[3]:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
                sl[3]:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
                sl[3]:SetWidth(cap)
                sl[2]:SetPoint("TOPLEFT", sl[1], "TOPRIGHT", 0, 0)
                sl[2]:SetPoint("BOTTOMRIGHT", sl[3], "BOTTOMLEFT", 0, 0)
                b._psSlices = sl

                local hl = b:CreateTexture(nil, "HIGHLIGHT")
                hl:SetPoint("TOPLEFT", 1, -1)
                hl:SetPoint("BOTTOMRIGHT", -1, 1)
                hl:SetBlendMode("ADD")
                hl:SetAlpha(0.18)
                SetAtlasUV(hl, ATLAS.BTN_GREEN)
                b:SetHighlightTexture(hl)
            end
        else
            b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        end
        if not b._psGoldWash then
            local gw = b:CreateTexture(nil, "BORDER")
            gw:SetPoint("TOPLEFT", 3, -3)
            gw:SetPoint("BOTTOMRIGHT", -3, 3)
            gw:SetTexture(WHITE)
            gw:SetVertexColor(0.92, 0.72, 0.24, 0.16)
            gw:Hide()
            b._psGoldWash = gw

            local gl = b:CreateTexture(nil, "OVERLAY")
            gl:SetHeight(2)
            gl:SetPoint("BOTTOMLEFT", 6, 2)
            gl:SetPoint("BOTTOMRIGHT", -6, 2)
            gl:SetTexture(WHITE)
            gl:SetVertexColor(0.95, 0.78, 0.30, 0.90)
            gl:Hide()
            b._psGoldLine = gl

            local gr = CreateFrame("Frame", nil, b)
            gr:SetAllPoints(b)
            gr:SetBackdrop({ edgeFile = WHITE, edgeSize = 1 })
            gr:SetBackdropBorderColor(0.84, 0.68, 0.30, 0.42)
            gr:Hide()
            b._psGoldRing = gr
        end
        PS.PaintBtn(b, kind or "dark")
    end
    function PS.StyleTab(b, kind)
        if not b then return end
        b._psIsTab = true
        PS.StyleBtn(b, kind or "dark")
    end
    function PS.StylePill(b, kind)
        if not b then return end
        b._psIsPill = true
        PS.StyleBtn(b, kind or "dark")
    end
    function PS.MakeBtn(parent, w, h, text, kind, fontObj)
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(w, h)
        PS.StyleBtn(b, kind or "dark")
        local fs = b:CreateFontString(nil, "OVERLAY", fontObj or "GameFontHighlightSmall")
        fs:SetPoint("CENTER", 0, 0)
        fs:SetText(text or "")
        PS.ApplyFont(fs, "B", math.min(13, math.max(11, math.floor((h or 24) * 0.54))))
        b.label = fs
        return b
    end
    function PS.StyleScrollRow(r, isOdd)
        if not r then return end
        if PS.CheckPbgTex("row") and PS.CheckPbgTex("row_hover") then
            r:SetBackdrop(nil)
            local h = (r.GetHeight and r:GetHeight()) or 28
            local flat = r:CreateTexture(nil, "BACKGROUND")
            flat:SetPoint("TOPLEFT", 1, -1)
            flat:SetPoint("BOTTOMRIGHT", -1, 1)
            flat:SetTexture(WHITE)
            flat:SetVertexColor(0.055, 0.062, 0.085, isOdd and 0.44 or 0.16)
            r._psFlatBg = flat

            local sep = r:CreateTexture(nil, "BORDER")
            sep:SetHeight(1)
            sep:SetPoint("BOTTOMLEFT", 8, 0)
            sep:SetPoint("BOTTOMRIGHT", -8, 0)
            sep:SetTexture(WHITE)
            sep:SetVertexColor(0.42, 0.46, 0.56, 0.10)
            r._psSep = sep

            local bg3 = PS.MakeSlice3(r, PBG_TEX_DIR .. "row", "BACKGROUND", h, 0.25)
            bg3:SetVertexColor(0.30, 0.33, 0.40)
            bg3:SetAlpha(isOdd and 0.18 or 0.10)
            r._psRowBg = bg3

            local hv3 = PS.MakeSlice3(r, PBG_TEX_DIR .. "row_hover", "HIGHLIGHT", h, 0.25)
            hv3:SetVertexColor(0.95, 0.78, 0.36)
            hv3:SetAlpha(0.32)
            r._psRowHov = hv3
        elseif PS.CheckPrimeTex("panel") then
            r:SetBackdrop({ bgFile = WHITE })
            r:SetBackdropColor(0.05, 0.055, 0.07, isOdd and 0.48 or 0.28)
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(r)
            hl:SetTexture(0.92, 0.74, 0.28, 0.13)
            r:SetHighlightTexture(hl)
        else
            r:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
            r:SetBackdropColor(0.055, 0.06, 0.08, isOdd and 0.42 or 0.22)
            r:SetBackdropBorderColor(0.42, 0.38, 0.30, 0.12)
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(r)
            hl:SetTexture(0.92, 0.74, 0.28, 0.13)
            r:SetHighlightTexture(hl)
        end
    end
    function PS.StyleInput(wrap)
        if not wrap then return end
        wrap:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        wrap:SetBackdropColor(0.025, 0.030, 0.042, 0.78)
        wrap:SetBackdropBorderColor(0.42, 0.46, 0.56, 0.20)
        if PS.CheckPbgTex("row") then
            local h = (wrap.GetHeight and wrap:GetHeight()) or 20
            wrap._psInBg = PS.MakeSlice3(wrap, PBG_TEX_DIR .. "row", "BACKGROUND", h, 0.25)
            wrap._psInBg:SetVertexColor(0.34, 0.38, 0.46)
            wrap._psInBg:SetAlpha(0.30)
        end
    end
    function PS.WireEditBox(eb, wrap)
        if not eb then return end
        local targetWrap = wrap or eb
        if eb.EnableMouse then eb:EnableMouse(true) end
        if eb.SetAutoFocus then eb:SetAutoFocus(false) end
        if eb.SetFontObject and GameFontHighlightSmall then eb:SetFontObject(GameFontHighlightSmall) end
        if eb.SetTextColor then eb:SetTextColor(0.95, 0.96, 0.98, 1) end
        if wrap and wrap ~= eb and wrap.EnableMouse then
            wrap:EnableMouse(true)
            wrap:SetScript("OnMouseDown", function()
                if eb.SetFocus then eb:SetFocus() end
            end)
        end
        if eb.SetScript then
            eb:SetScript("OnMouseDown", function(self)
                if self.SetFocus then self:SetFocus() end
            end)
        end
        if targetWrap and not targetWrap._psFocusRing then
            local fr = CreateFrame("Frame", nil, targetWrap)
            fr:SetAllPoints(targetWrap)
            fr:SetBackdrop({ edgeFile = WHITE, edgeSize = 1 })
            fr:SetBackdropBorderColor(0.94, 0.78, 0.34, 0.72)
            fr:Hide()
            targetWrap._psFocusRing = fr
        end
        if eb.HookScript then
            eb:HookScript("OnEditFocusGained", function()
                if targetWrap and targetWrap._psFocusRing then targetWrap._psFocusRing:Show() end
            end)
            eb:HookScript("OnEditFocusLost", function()
                if targetWrap and targetWrap._psFocusRing then targetWrap._psFocusRing:Hide() end
            end)
        end
    end
    function PS.AnchorSideTooltip(tt, row, winFrame)
        if not tt or not row then return end
        local wf = winFrame
        if tt.SetClampedToScreen then tt:SetClampedToScreen(true) end
        local scrRight = (UIParent and UIParent.GetRight and UIParent:GetRight()) or 1024
        local wRight = (wf and wf.GetRight and wf:GetRight())
        local wLeft = (wf and wf.GetLeft and wf:GetLeft())
        local wTop = (wf and wf.GetTop and wf:GetTop())
        if wRight and wLeft and wTop then
            tt:SetOwner(row, "ANCHOR_NONE")
            tt:ClearAllPoints()
            local scrTop = (UIParent and UIParent.GetTop and UIParent:GetTop()) or wTop
            local minSafeY = scrTop - 135
            local rTop = row and row.GetTop and row:GetTop()
            local rBot = row and row.GetBottom and row:GetBottom()
            local wBot = wf.GetBottom and wf:GetBottom()
            local targetY = rTop and math.min(rTop + 16, minSafeY) or math.min(wTop - 48, minSafeY)
            local dy = math.min(-44, targetY - wTop)
            if (scrRight - wRight) >= 290 then
                tt:SetPoint("TOPLEFT", wf, "TOPRIGHT", 8, dy)
            elseif wLeft >= 290 then
                tt:SetPoint("TOPRIGHT", wf, "TOPLEFT", -8, dy)
            else
                -- На компактных экранах выводим под/над строкой ниже полосы бафов
                local rMid = rTop and rBot and ((rTop + rBot) * 0.5)
                local wMid = wBot and ((wTop + wBot) * 0.5)
                if rMid and wMid and rMid < wMid then
                    local dyUp = (rTop + 6) - wTop
                    tt:SetPoint("BOTTOMRIGHT", wf, "TOPRIGHT", -22, dyUp)
                else
                    local rowOff = rBot and ((rBot - 6) - wTop) or dy
                    local dyDown = math.min(-152, math.min(minSafeY - wTop, rowOff))
                    tt:SetPoint("TOPRIGHT", wf, "TOPRIGHT", -22, dyDown)
                end
            end
        else
            tt:SetOwner(row, "ANCHOR_RIGHT")
        end
    end
    function PS.AttachScroll(parent, listHeight, rowH, visCount, onUpdateFn)
        local sf = CreateFrame("Frame", nil, parent)
        sf.offset = 0
        sf.total = 0
        sf.visCount = visCount
        sf:EnableMouseWheel(true)

        local BTN_H = 16
        local bar = CreateFrame("Frame", nil, sf)
        bar:SetWidth(14)
        bar:SetHeight(math.max(40, (listHeight or 100) - 4))
        bar:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 0, -2)
        bar:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 0, 2)
        bar:SetFrameLevel(((sf.GetFrameLevel and sf:GetFrameLevel()) or 1) + 6)
        bar:EnableMouse(true)
        bar:EnableMouseWheel(true)
        PS.StyleBox(bar, 0.56, false)
        bar:SetBackdropBorderColor(0.45, 0.38, 0.24, 0.18)

        local isDragging, dragStartY, dragStartOff = false, 0, 0
        local up, dn, thumb

        local function getCursorY()
            if type(GetCursorPosition) ~= "function" then return nil end
            local _, cy = GetCursorPosition()
            if not cy then return nil end
            local sc = (bar.GetEffectiveScale and bar:GetEffectiveScale()) or 1
            if not sc or sc <= 0 then sc = 1 end
            return cy / sc
        end

        local function paintThumb(active)
            if not thumb then return end
            if active then
                thumb:SetBackdropColor(0.98, 0.78, 0.30, 1.0)
                thumb:SetBackdropBorderColor(1.0, 0.92, 0.54, 1.0)
            else
                thumb:SetBackdropColor(0.82, 0.63, 0.22, 0.92)
                thumb:SetBackdropBorderColor(1.0, 0.86, 0.38, 0.95)
            end
        end

        local function layoutThumb()
            local maxOff = math.max(0, (sf.total or 0) - visCount)
            if maxOff <= 0 then
                isDragging = false
                bar:Hide()
                return
            end
            bar:Show()
            local bTop = bar.GetTop and bar:GetTop()
            local bBot = bar.GetBottom and bar:GetBottom()
            local bh = (bTop and bBot and (bTop > bBot)) and (bTop - bBot) or bar:GetHeight()
            if not bh or bh <= 1 then bh = math.max(40, (listHeight or 100) - 4) end
            local trackH = math.max(24, bh - (BTN_H * 2 + 4))
            local thumbH = math.max(20, math.floor(trackH * (visCount / math.max(1, sf.total))))
            if thumbH > trackH then thumbH = trackH end
            local travel = math.max(0, trackH - thumbH)
            sf._trackH = trackH
            sf._thumbH = thumbH
            sf._travel = travel
            if thumb then
                thumb:SetHeight(thumbH)
                local yOff = math.floor(travel * (sf.offset / maxOff) + 0.5)
                thumb:ClearAllPoints()
                thumb:SetPoint("TOP", bar, "TOP", 0, -(BTN_H + 2 + yOff))
            end
        end

        local function clampAndRefresh(newOff)
            local maxOff = math.max(0, (sf.total or 0) - visCount)
            newOff = math.floor((newOff or 0) + 0.5)
            if newOff < 0 then newOff = 0 end
            if newOff > maxOff then newOff = maxOff end
            sf.offset = newOff
            layoutThumb()
            if onUpdateFn then onUpdateFn(sf.offset) end
        end

        local function makeArrow(isUp)
            local b = CreateFrame("Button", nil, bar)
            b:SetSize(14, BTN_H)
            b:SetPoint(isUp and "TOP" or "BOTTOM", bar, isUp and "TOP" or "BOTTOM", 0, 0)
            b:SetFrameLevel(((bar.GetFrameLevel and bar:GetFrameLevel()) or 1) + 2)
            b:EnableMouse(true)
            b:EnableMouseWheel(true)
            PS.StyleBox(b, 0.92, false)
            b:SetBackdropBorderColor(0.58, 0.48, 0.25, 0.92)
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetPoint("TOPLEFT", 1, -1)
            hl:SetPoint("BOTTOMRIGHT", -1, 1)
            hl:SetTexture(0.95, 0.78, 0.28, 0.28)
            b:SetHighlightTexture(hl)
            local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            fs:SetPoint("CENTER", 0, isUp and -1 or 1)
            fs:SetText(isUp and "^" or "v")
            fs:SetTextColor(0.98, 0.84, 0.36)
            b._fs = fs
            local stepMag = math.max(1, math.floor(visCount / 5))
            b._step = isUp and -stepMag or stepMag
            b:SetScript("OnEnter", function(self)
                self:SetBackdropBorderColor(0.96, 0.78, 0.30, 1)
            end)
            b:SetScript("OnLeave", function(self)
                if not self._held then self:SetBackdropBorderColor(0.58, 0.48, 0.25, 0.92) end
            end)
            b:SetScript("OnMouseDown", function(self, mBtn)
                if mBtn and mBtn ~= "LeftButton" then return end
                self._held = true
                self._holdT = 0
                self._repT = 0
                self._upAt = nil
                self._mouseStepped = true
                self:SetBackdropBorderColor(1.0, 0.86, 0.36, 1)
                clampAndRefresh((sf.offset or 0) + self._step)
            end)
            b:SetScript("OnMouseUp", function(self, mBtn)
                if mBtn and mBtn ~= "LeftButton" then return end
                self._held = false
                self._holdT = 0
                self._repT = 0
                self._upAt = 0
                self:SetBackdropBorderColor(0.58, 0.48, 0.25, 0.92)
            end)
            b:SetScript("OnClick", function(self)
                if self._mouseStepped then
                    self._mouseStepped = false
                    self._upAt = nil
                    return
                end
                clampAndRefresh((sf.offset or 0) + self._step)
            end)
            return b
        end

        up = makeArrow(true)
        dn = makeArrow(false)

        thumb = CreateFrame("Button", nil, bar)
        thumb:SetSize(12, 24)
        thumb:SetPoint("TOP", bar, "TOP", 0, -(BTN_H + 2))
        thumb:SetFrameLevel(((bar.GetFrameLevel and bar:GetFrameLevel()) or 1) + 2)
        thumb:EnableMouse(true)
        thumb:EnableMouseWheel(true)
        PS.StyleBox(thumb, 0.94, true)
        paintThumb(false)
        local thl = thumb:CreateTexture(nil, "HIGHLIGHT")
        thl:SetPoint("TOPLEFT", 1, -1)
        thl:SetPoint("BOTTOMRIGHT", -1, 1)
        thl:SetTexture(1.0, 0.88, 0.42, 0.26)
        thumb:SetHighlightTexture(thl)

        thumb:SetScript("OnEnter", function() paintThumb(true) end)
        thumb:SetScript("OnLeave", function() if not isDragging then paintThumb(false) end end)
        thumb:SetScript("OnMouseDown", function(_, mBtn)
            if mBtn and mBtn ~= "LeftButton" then return end
            local maxOff = math.max(0, (sf.total or 0) - visCount)
            if maxOff <= 0 then return end
            local cy = getCursorY()
            dragStartY = cy or 0
            dragStartOff = sf.offset or 0
            isDragging = (cy ~= nil)
            paintThumb(true)
        end)
        thumb:SetScript("OnMouseUp", function(_, mBtn)
            if mBtn and mBtn ~= "LeftButton" then return end
            isDragging = false
            paintThumb(false)
        end)

        bar:SetScript("OnMouseDown", function(self, mBtn)
            if mBtn and mBtn ~= "LeftButton" then return end
            local maxOff = math.max(0, (sf.total or 0) - visCount)
            if maxOff <= 0 then return end
            local cy = getCursorY()
            local bTop = self.GetTop and self:GetTop()
            local travel = sf._travel or 0
            if cy and bTop and travel > 0 then
                local frac = ((bTop - (BTN_H + 2)) - (sf._thumbH or 20) * 0.5 - cy) / travel
                if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
                clampAndRefresh(math.floor(frac * maxOff + 0.5))
                dragStartY = cy
                dragStartOff = sf.offset or 0
                isDragging = true
                paintThumb(true)
            else
                local pg = math.max(1, visCount - 1)
                local bCen = (bTop and self.GetBottom and self:GetBottom()) and ((bTop + self:GetBottom()) * 0.5)
                if cy and bCen and cy > bCen then pg = -pg end
                clampAndRefresh((sf.offset or 0) + pg)
            end
        end)
        bar:SetScript("OnMouseUp", function(_, mBtn)
            if mBtn and mBtn ~= "LeftButton" then return end
            isDragging = false
            paintThumb(false)
        end)
        bar:SetScript("OnHide", function()
            isDragging = false
            up._held = false; up._mouseStepped = false; up._upAt = nil
            dn._held = false; dn._mouseStepped = false; dn._upAt = nil
            up:SetBackdropBorderColor(0.58, 0.48, 0.25, 0.92)
            dn:SetBackdropBorderColor(0.58, 0.48, 0.25, 0.92)
            paintThumb(false)
        end)
        bar:SetScript("OnSizeChanged", function()
            if (sf.total or 0) > visCount then layoutThumb() end
        end)
        local stepBtns = { up, dn }
        bar:SetScript("OnUpdate", function(_, elapsed)
            if not isDragging and not up._held and not dn._held and not up._mouseStepped and not dn._mouseStepped then
                return
            end
            if (isDragging or up._held or dn._held) and type(IsMouseButtonDown) == "function" and not IsMouseButtonDown("LeftButton") then
                isDragging = false
                up._held = false
                dn._held = false
                up:SetBackdropBorderColor(0.58, 0.48, 0.25, 0.92)
                dn:SetBackdropBorderColor(0.58, 0.48, 0.25, 0.92)
                paintThumb(false)
            end
            local el = elapsed or 0
            if isDragging then
                local cy = getCursorY()
                local travel = sf._travel or 0
                local maxOff = math.max(0, (sf.total or 0) - visCount)
                if cy and travel > 0 and maxOff > 0 then
                    local dy = dragStartY - cy
                    local tgt = math.floor(dragStartOff + (dy / travel) * maxOff + 0.5)
                    if tgt < 0 then tgt = 0 elseif tgt > maxOff then tgt = maxOff end
                    if tgt ~= (sf.offset or 0) then clampAndRefresh(tgt) end
                end
            end
            for _, btn in ipairs(stepBtns) do
                if btn._held then
                    btn._holdT = (btn._holdT or 0) + el
                    if btn._holdT >= 0.28 then
                        btn._repT = (btn._repT or 0) + el
                        if btn._repT >= 0.065 then
                            btn._repT = 0
                            clampAndRefresh((sf.offset or 0) + btn._step)
                        end
                    end
                elseif btn._mouseStepped then
                    btn._upAt = (btn._upAt or 0) + el
                    if btn._upAt >= 0.12 then
                        btn._mouseStepped = false
                        btn._upAt = nil
                    end
                end
            end
        end)

        local function onWheel(_, delta)
            local step = (delta > 0) and -2 or 2
            clampAndRefresh((sf.offset or 0) + step)
        end
        sf:SetScript("OnMouseWheel", onWheel)
        bar:SetScript("OnMouseWheel", onWheel)
        up:SetScript("OnMouseWheel", onWheel)
        dn:SetScript("OnMouseWheel", onWheel)
        thumb:SetScript("OnMouseWheel", onWheel)

        function sf:SetTotal(totalCount, keepOffset)
            sf.total = totalCount or 0
            clampAndRefresh(keepOffset and (sf.offset or 0) or 0)
        end
        sf._bar = bar
        sf._up = up
        sf._dn = dn
        sf._thumb = thumb
        sf._OnWheel = function(arg1, arg2, arg3)
            onWheel(sf, (type(arg1) == "number" and arg1) or (type(arg2) == "number" and arg2) or arg3 or 0)
        end
        sf._ScrollTo = function(arg1, arg2)
            clampAndRefresh((type(arg1) == "number" and arg1) or arg2 or 0)
        end
        return sf
    end

    local function ApplyCleanTexCoord(tex, path)
        if not tex or not tex.SetTexCoord then return end
        if type(path) == "string" and path:find("PrimeHub\\tex\\", 1, true) then
            tex:SetTexCoord(0, 1, 0, 1)
        else
            tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
    end
    function PS.AttachBtnIcon(btn, primeRel, fallbackIcon, iconSz)
        if not btn then return nil end
        local sz = iconSz or 14
        local texPath = PS.PrimeTex(primeRel, fallbackIcon)
        if not texPath then return nil end
        local ic = btn._psIcon
        if not ic then
            ic = btn:CreateTexture(nil, "ARTWORK")
            ic:SetSize(sz, sz)
            ic:SetPoint("LEFT", btn, "LEFT", 6, 0)
            btn._psIcon = ic
            if btn.label then
                btn.label:ClearAllPoints()
                btn.label:SetPoint("LEFT", ic, "RIGHT", 4, 0)
                btn.label:SetPoint("RIGHT", btn, "RIGHT", -5, 0)
                btn.label:SetJustifyH("CENTER")
            end
        end
        ic:SetTexture(texPath)
        ApplyCleanTexCoord(ic, texPath)
        return ic
    end
    function PS.MakeMedallion(parent, size, primeRel, fallbackIcon, withGlow)
        local sz = size or 28
        local f = CreateFrame("Frame", nil, parent)
        f:SetSize(sz, sz)
        local hasPrimeFrame = PS.CheckPrimeTex("slot_back") and PS.CheckPrimeTex("slot_ring")
        local texPath = PS.PrimeTex(primeRel, fallbackIcon)
        local isPrimeArt = (type(texPath) == "string") and (texPath:find("PrimeHub\\tex\\", 1, true) ~= nil)
        if withGlow and PS.CheckPrimeTex("glow_round") then
            local gl = f:CreateTexture(nil, "BORDER")
            gl:SetTexture(PRIME_TEX_DIR .. "glow_round")
            gl:SetBlendMode("ADD")
            gl:SetSize(sz + 14, sz + 14)
            gl:SetPoint("CENTER", f, "CENTER", 0, 0)
            gl:SetAlpha(0.28)
            f._glow = gl
        end
        if isPrimeArt then
            -- Готовый медальон PrimeHub уже имеет собственный обод - не оборачиваем его во второй slot_ring
            local ic = f:CreateTexture(nil, "ARTWORK")
            ic:SetAllPoints(f)
            ic:SetTexture(texPath)
            ApplyCleanTexCoord(ic, texPath)
            f.icon = ic
        elseif hasPrimeFrame then
            local back = f:CreateTexture(nil, "BACKGROUND")
            back:SetTexture(PRIME_TEX_DIR .. "slot_back")
            back:SetAllPoints(f)
            f._back = back
            local ic = f:CreateTexture(nil, "ARTWORK")
            local inner = math.max(12, math.floor(sz * 0.66 + 0.5))
            ic:SetSize(inner, inner)
            ic:SetPoint("CENTER", f, "CENTER", 0, 0)
            if texPath then
                ic:SetTexture(texPath)
                ApplyCleanTexCoord(ic, texPath)
            end
            f.icon = ic
            local ov = CreateFrame("Frame", nil, f)
            ov:SetAllPoints(f)
            local ring = ov:CreateTexture(nil, "OVERLAY")
            ring:SetTexture(PRIME_TEX_DIR .. "slot_ring")
            ring:SetAllPoints(ov)
            f._ring = ring
        else
            PS.StyleBox(f, 0.85, true)
            local ic = f:CreateTexture(nil, "ARTWORK")
            ic:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -2)
            ic:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
            if texPath then
                ic:SetTexture(texPath)
                ApplyCleanTexCoord(ic, texPath)
            end
            f.icon = ic
        end
        function f:SetIconTex(newPath)
            if self.icon and newPath then
                self.icon:SetTexture(newPath)
                ApplyCleanTexCoord(self.icon, newPath)
            end
        end
        return f
    end
    function PS.StyleCheck(chk, mark, on)
        if not chk then return end
        local hasPrimeChk = PS.CheckPrimeTex("ic_check_s")
        if hasPrimeChk and not chk._primeChkTex then
            local ct = chk:CreateTexture(nil, "OVERLAY")
            ct:SetSize(13, 13)
            ct:SetPoint("CENTER", chk, "CENTER", 0, 0)
            ct:SetTexture(PRIME_TEX_DIR .. "ic_check_s")
            ct:SetVertexColor(0.42, 0.96, 0.50, 1)
            chk._primeChkTex = ct
        end
        if on then
            chk:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
            chk:SetBackdropColor(0.06, 0.20, 0.11, 0.85)
            chk:SetBackdropBorderColor(0.28, 0.80, 0.44, 0.60)
            if chk._primeChkTex then
                chk._primeChkTex:Show()
                if mark then mark:SetText("") end
            elseif mark then
                mark:SetText("|cff4ade80V|r")
            end
        else
            chk:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
            chk:SetBackdropColor(0.03, 0.035, 0.048, 0.72)
            chk:SetBackdropBorderColor(0.45, 0.48, 0.58, 0.20)
            if chk._primeChkTex then chk._primeChkTex:Hide() end
            if mark then mark:SetText("") end
        end
    end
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

local QUAL_HEX = {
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
    Classic = "Classic",
}
local ERA_EXP = {
    WotLK = 3,
    TBC = 2,
    Classic = 1,
}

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

local function AppendSourcesToTooltip(tt, itemId, maxLines)
    local src = AP:GetItemSources(itemId)
    if not src or not src.list or #src.list == 0 then
        if src and src.hasServerSources == false then
            tt:AddLine("|cff94a3b8Источники еще не запрошены с сервера...|r", 1, 1, 1)
            AP:RequestItemSources(itemId, false)
        end
        return
    end
    tt:AddLine(" ")
    tt:AddLine("|cffffd200Источники получения:|r", 1, 1, 1)
    local shown = 0
    for _, sc in ipairs(src.list) do
        if shown >= (maxLines or 5) then
            tt:AddLine(string.format("  |cff94a3b8... и еще %d источник(ов)|r", #src.list - shown), 1, 1, 1)
            break
        end
        local sType = (AP.SOURCE_TYPES and AP.SOURCE_TYPES[sc.st]) or "?"
        local zPart = (sc.zoneName and sc.zoneName ~= "") and (" (" .. sc.zoneName .. ")") or ""
        local extra = ""
        if sc.st == 4 then
            local qStatus = sc.qDone and "|cff40ff40[Вып]|r " or "|cffffd200[Кв]|r "
            local chStr = (sc.qlen and sc.qlen > 1) and string.format(" [цепочка %d]", sc.qlen) or ""
            local gStr = (sc.giver and sc.giver ~= "") and (" - от: " .. sc.giver) or ""
            tt:AddLine("  " .. qStatus .. (sc.name or ("Задание #" .. tostring(sc.smp))) .. chStr .. gStr .. zPart, 0.92, 0.90, 0.85, true)
            if sc.chainNames and #sc.chainNames > 1 then
                local chList = {}
                for ci, cn in ipairs(sc.chainNames) do
                    if ci <= 4 then table.insert(chList, cn) end
                end
                if #sc.chainNames > 4 then table.insert(chList, "...") end
                tt:AddLine("    |cffb0a080Цепочка: " .. table.concat(chList, " -> ") .. "|r", 1, 1, 1, true)
            end
        else
            if sc.chance and sc.chance > 0 then
                extra = " (" .. AP.FormatChance(sc.chance) .. ")"
            end
            tt:AddLine("  |cffd8c8a8[" .. sType .. "]|r " .. ((sc.name and sc.name ~= "") and sc.name or "?") .. zPart .. extra, 0.92, 0.90, 0.85, true)
        end
        shown = shown + 1
    end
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

    local gStr = gift.active and ("|cffa855f7" .. (gift.name or "Дар") .. "|r |cff94a3b8(" .. (gift.remText or "?") .. ")|r") or "|cff64748bБез дара дня|r"
    mainFrame.subText:SetText(string.format("%s  |cff475569-|r  %s  |cff475569-|r  |cff64748b%d предм.|r", gStr, talStr, tonumber(bi.items) or 0))

    local showHeaderLinks = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkHeaderLinks")
    if showHeaderLinks then
        if ms.claimable and ms.claimable > 0 then
            mainFrame.claimBtn:SetWidth(98)
            mainFrame.claimBtn.label:SetText("Вехи (+" .. ms.claimable .. ")")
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

        r.txt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(r.txt, "R", 11.5)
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
    local eraTxt = (z.exp == 3 and "WotLK") or (z.exp == 2 and "TBC") or (z.exp == 1 and "Classic") or ""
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
    local pct = math.min(100, math.max(0, math.floor((done / total) * 100 + 0.5)))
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

    r.idxTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.idxTxt:SetPoint("LEFT", r, "LEFT", 6, 0)
    r.idxTxt:SetSize(24, 16)
    r.idxTxt:SetJustifyH("LEFT")
    PS.ApplyFont(r.idxTxt, "R", 11)
    if r.idxTxt.SetWordWrap then r.idxTxt:SetWordWrap(false) end

    r.icBox = CreateFrame("Frame", nil, r)
    r.icBox:SetSize(28, 28)
    r.icBox:SetPoint("LEFT", r.idxTxt, "RIGHT", 4, 0)
    r.icBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    r.icBox:SetBackdropColor(0.02, 0.025, 0.035, 0.85)
    r.icBox:SetBackdropBorderColor(0.45, 0.48, 0.56, 0.24)
    r.ic = r.icBox:CreateTexture(nil, "ARTWORK")
    r.ic:SetPoint("TOPLEFT", 2, -2)
    r.ic:SetPoint("BOTTOMRIGHT", -2, 2)
    r.ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    r.nameTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.nameTxt:SetPoint("TOPLEFT", r.icBox, "TOPRIGHT", 8, -1)
    r.nameTxt:SetSize(296, 15)
    r.nameTxt:SetJustifyH("LEFT")
    PS.ApplyFont(r.nameTxt, "B", 12.5)
    if r.nameTxt.SetWordWrap then r.nameTxt:SetWordWrap(false) end

    r.subTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.subTxt:SetPoint("BOTTOMLEFT", r.icBox, "BOTTOMRIGHT", 8, 0)
    r.subTxt:SetSize(296, 13)
    r.subTxt:SetJustifyH("LEFT")
    PS.ApplyFont(r.subTxt, "R", 11)
    if r.subTxt.SetWordWrap then r.subTxt:SetWordWrap(false) end

    r.cntTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.cntTxt:SetPoint("TOPLEFT", r.nameTxt, "TOPRIGHT", 8, 0)
    r.cntTxt:SetSize(174, 14)
    r.cntTxt:SetJustifyH("LEFT")
    PS.ApplyFont(r.cntTxt, "R", 11.5)
    if r.cntTxt.SetWordWrap then r.cntTxt:SetWordWrap(false) end

    r.progBg = CreateFrame("Frame", nil, r)
    r.progBg:SetPoint("TOPLEFT", r.cntTxt, "BOTTOMLEFT", 0, -3)
    r.progBg:SetSize(172, 11)
    r.progBg:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    r.progBg:SetBackdropColor(0.02, 0.025, 0.035, 0.86)
    r.progBg:SetBackdropBorderColor(0.32, 0.35, 0.44, 0.22)

    r.progFill = r.progBg:CreateTexture(nil, "ARTWORK")
    r.progFill:SetPoint("TOPLEFT", r.progBg, "TOPLEFT", 1, -1)
    r.progFill:SetPoint("BOTTOMLEFT", r.progBg, "BOTTOMLEFT", 1, 1)
    r.progFill:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
    r.progFill:SetWidth(1)

    r.progTxt = r.progBg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(r.progTxt, "B", 11)
    r.progTxt:SetAllPoints(r.progBg)
    r.progTxt:SetJustifyH("CENTER")
    r.progTxt:SetJustifyV("MIDDLE")

    r.tpBtn = PS.MakeBtn(r, 34, 22, "ТП", "green")
    r.tpBtn:SetPoint("RIGHT", r, "RIGHT", -5, 0)

    r.ejBtn = PS.MakeBtn(r, 50, 22, "Вещи", "dark")
    r.ejBtn:SetPoint("RIGHT", r.tpBtn, "LEFT", -4, 0)

    r.statTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(r.statTxt, "B", 12)
    r.statTxt:SetPoint("RIGHT", r.ejBtn, "LEFT", -8, 0)
    r.statTxt:SetSize(76, 16)
    r.statTxt:SetJustifyH("RIGHT")
    if r.statTxt.SetWordWrap then r.statTxt:SetWordWrap(false) end

    return r
end

local TOP_DIFF_BITS = { [1] = 1, [2] = 2, [3] = 4, [4] = 8 }
local function FindZoneMatchingItems(zoneId, qNorm, diffF, scope)
    if not zoneId or not qNorm or qNorm == "" then return nil end
    local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneId]) or zoneId
    local zMeta = (AP.Data and AP.Data.Zones and AP.Data.Zones[topId]) or {}
    local maxDiffs = (type(AP.GetZoneMaxDiffs) == "function") and AP:GetZoneMaxDiffs(topId, zMeta.isRaid, zMeta.exp) or 1
    local needBit = (diffF and diffF > 0 and maxDiffs > 1) and TOP_DIFF_BITS[diffF] or nil

    local srvItems = AP.serverZoneItems and AP.serverZoneItems[topId]
    local staticList = AP.Data and AP.Data.ZoneItems and AP.Data.ZoneItems[topId]
    local seen = {}
    local count, firstId, firstName = 0, nil, nil

    local function checkItem(eid)
        if not eid or seen[eid] then return end
        seen[eid] = true
        local usable, accOk = AP:CanHeroAbsorb(eid)
        local allowed = (scope == "account") and accOk or usable
        if not allowed then return end
        local rec = AP.ParseItemRecord(eid)
        local srv = srvItems and srvItems[eid]
        if needBit then
            local dMask = (srv and srv.modeMask and srv.modeMask > 0) and srv.modeMask or rec.diffMask
            if (not dMask or dMask == 0) and zMeta.exp and zMeta.exp > 0 and rec.ilvl and rec.ilvl > 0 and type(AP.InferRuntimeDiffMask) == "function" then
                dMask = AP:InferRuntimeDiffMask(topId, eid, rec.ilvl, zMeta.isRaid, zMeta.exp)
            end
            if maxDiffs == 2 and dMask and dMask >= 4 then
                local clamped = 0
                if bit and bit.band then
                    if bit.band(dMask, 1) ~= 0 or bit.band(dMask, 4) ~= 0 then clamped = clamped + 1 end
                    if bit.band(dMask, 2) ~= 0 or bit.band(dMask, 8) ~= 0 then clamped = clamped + 2 end
                else
                    clamped = (dMask >= 8) and 2 or 1
                end
                dMask = clamped
            end
            if dMask and dMask > 0 then
                local hit = (bit and bit.band) and (bit.band(dMask, needBit) ~= 0) or (math.floor(dMask / needBit) % 2 == 1)
                if not hit then return end
            end
        end
        local nm = rec.name
        if (not nm or nm == "") and type(GetItemInfo) == "function" then
            nm = GetItemInfo(eid)
        end
        if nm and nm ~= "" and AP.Norm(nm):find(qNorm, 1, true) then
            count = count + 1
            if not firstId then
                firstId = eid
                firstName = nm
            end
        end
    end

    if staticList then
        for _, eid in ipairs(staticList) do checkItem(eid) end
    end
    if srvItems then
        for eid in pairs(srvItems) do checkItem(eid) end
    end
    if count > 0 then
        return { count = count, firstId = firstId, firstName = firstName }
    end
    return nil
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

        if topMode == "forge" then
            local fb = z.forgeByTier or {}
            local tParts = {}
            if (fb[0] or 0) > 0 then table.insert(tParts, "|cffffffffОб " .. fb[0] .. "|r") end
            if (fb[1] or 0) > 0 then table.insert(tParts, "|cffa335eeЭп " .. fb[1] .. "|r") end
            if (fb[2] or 0) > 0 then table.insert(tParts, "|cffff8000Лг " .. fb[2] .. "|r") end
            local tStr = (#tParts > 0) and ("  " .. table.concat(tParts, " ")) or ""
            r.cntTxt:SetText(string.format("|cfffbbf24Ковка %d|r%s", z.forgeCount or 0, tStr))
            r.statTxt:SetText("|cfffbbf24+" .. FormatShortStat(z.forgeRemainStats or 0) .. "|r")
        elseif topMode == "wednesday" then
            local fb = z.forgeByTier or {}
            local tParts = {}
            if (fb[0] or 0) > 0 then table.insert(tParts, "|cffffffffОб " .. fb[0] .. "|r") end
            if (fb[1] or 0) > 0 then table.insert(tParts, "|cffa335eeЭп " .. fb[1] .. "|r") end
            if (fb[2] or 0) > 0 then table.insert(tParts, "|cffff8000Лг " .. fb[2] .. "|r") end
            local tStr = (#tParts > 0) and (" " .. table.concat(tParts, " ")) or ""
            r.cntTxt:SetText(string.format("|cff4ade80Нов. %d|r  |cfffbbf24Ков. %d|r%s",
                z.newCount or 0, z.forgeCount or 0, tStr))
            r.statTxt:SetText("|cfffbbf24+" .. FormatShortStat(z.totalRemainStats or 0) .. "|r")
        else
            local nrNote = ((z.noReqCount or 0) > 0) and ("  |cff94a3b81у:" .. z.noReqCount .. "|r") or ""
            r.cntTxt:SetText(string.format("|cff4ade80Нов. %d|r  |cfffbbf24Ков. %d|r%s",
                z.newCount or 0, z.forgeCount or 0, nrNote))
            r.statTxt:SetText("|cff4ade80+" .. FormatShortStat(z.newMaxStats or 0) .. "|r")
        end
        UpdateRowProgressBar(r, z.completedCount, z.totalPool)

        r.ejBtn:Show()
        if talActive then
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

    local filterBar = CreateFrame("Frame", nil, box)
    filterBar:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
    filterBar:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, 0)
    filterBar:SetHeight(58)
    filterBar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    filterBar:SetBackdropColor(0.032, 0.036, 0.048, 0.42)
    local fbLine = filterBar:CreateTexture(nil, "BORDER")
    fbLine:SetHeight(1)
    fbLine:SetPoint("BOTTOMLEFT", 6, 0)
    fbLine:SetPoint("BOTTOMRIGHT", -6, 0)
    fbLine:SetTexture("Interface\\Buttons\\WHITE8X8")
    fbLine:SetVertexColor(0.62, 0.52, 0.28, 0.16)

    -- Строка 1: Режимы + Обхват + Обновить + Сброс
    local modeDefs = {
        { key = "new", label = "Новые", w = 78, tip = "Показывает подземелья и рейды, где осталось больше всего еще не изученных вами предметов." },
        { key = "forge", label = "Ковка -> 90%", w = 104, tip = "Показывает инсты, где выпадают вещи с незавершенной ковкой (Эпик / Легенд / Титан) для добивания бонусных статов." },
        { key = "wednesday", label = "Дар среды", w = 94, tip = "Режим для среды: объединяет все недокованные вещи (включая вещи в вашем Банке вещей и сумках), которые выгоднее всего ковать при скидке." },
        { key = "noreq", label = "С 1-го ур.", w = 90, tip = "Предметы без требования 80-го уровня: удобно для быстрой прокачки поглощения на альтах и в открытом мире." },
    }
    local modeBtns = {}
    local mx = 8
    for _, md in ipairs(modeDefs) do
        local b = PS.MakeBtn(filterBar, md.w, 22, md.label, "dark")
        PS.StyleTab(b, "dark")
        b:SetPoint("TOPLEFT", filterBar, "TOPLEFT", mx, -6)
        mx = mx + md.w + 6
        b:SetScript("OnClick", function()
            AP:SetSetting("topMode", md.key)
            box.RefreshData()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText("|cffffd200Режим: " .. md.label .. "|r")
            GameTooltip:AddLine(md.tip, 0.9, 0.9, 0.9, true)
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
        AP:RequestServerSync(true)
        if type(RequestRaidInfo) == "function" then pcall(RequestRaidInfo) end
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

    -- Строка 2: Категория + Эра + Сложность/Локация + КД + Квесты + Сорт + Поиск
    local kindBtn = PS.MakeBtn(filterBar, 92, 20, "Тип: Все", "dark")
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

    local eraBtn = PS.MakeBtn(filterBar, 88, 20, "Эра: Все", "dark")
    eraBtn:SetPoint("LEFT", kindBtn, "RIGHT", 4, 0)
    eraBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    eraBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            AP:SetSetting("eraFilter", "All")
            box.RefreshData()
            return
        end
        local c = AP:GetSetting("eraFilter")
        local nxt = (c == "All" and "WotLK") or (c == "WotLK" and "TBC") or (c == "TBC" and "Classic") or "All"
        AP:SetSetting("eraFilter", nxt)
        box.RefreshData()
    end)

    local diffBtn = PS.MakeBtn(filterBar, 110, 20, "Слож.: Все", "dark")
    box._diffBtn = diffBtn
    diffBtn:SetPoint("LEFT", eraBtn, "RIGHT", 4, 0)
    diffBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    diffBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            AP:SetSetting("diffFilter", 0)
            box.RefreshData()
            return
        end
        local cur = tonumber(AP:GetSetting("diffFilter")) or 0
        local maxCycle = (AP:GetSetting("kindFilter") == "Dungeon") and 2 or 4
        local nxt = (cur >= maxCycle) and 0 or (cur + 1)
        AP:SetSetting("diffFilter", nxt)
        box.RefreshData()
    end)

    local locBtn = PS.MakeBtn(filterBar, 110, 20, "Локация: Все", "dark")
    locBtn:SetPoint("LEFT", eraBtn, "RIGHT", 4, 0)
    locBtn.label:SetWidth(98)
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

    local cdBtn = PS.MakeBtn(filterBar, 64, 20, "Без КД", "dark")
    cdBtn:SetPoint("LEFT", diffBtn, "RIGHT", 4, 0)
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

    local hqBtn = PS.MakeBtn(filterBar, 68, 20, "Без кв.", "dark")
    hqBtn:SetPoint("LEFT", cdBtn, "RIGHT", 4, 0)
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

    local sortBtn = PS.MakeBtn(filterBar, 102, 20, "Сорт: Рейтинг", "dark")
    sortBtn:SetPoint("LEFT", hqBtn, "RIGHT", 4, 0)
    sortBtn:SetScript("OnClick", function()
        local c = AP:GetSetting("sortBy")
        local nxt = (c == "default" and "count") or (c == "count" and "stats") or "default"
        AP:SetSetting("sortBy", nxt)
        box.RefreshData()
    end)
    sortBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("|cffffd200Порядок списка инстов|r")
        GameTooltip:AddLine("ЛКМ: переключает сортировку:\n- Рейтинг (оптимально по пользе)\n- Кол-во (где больше всего вещей)\n- Статы (где выше прибавка к характеристикам)", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    sortBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    for _, pb in ipairs({ kindBtn, eraBtn, diffBtn, locBtn, cdBtn, hqBtn, sortBtn }) do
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
        searchWrap:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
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

    local searchPh = searchWrap:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    searchPh:SetPoint("LEFT", searchWrap, "LEFT", 8, 0)
    PS.ApplyFont(searchPh, "R", 12)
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
        if t == "" then
            searchPh:Show(); searchClr:Hide()
        else
            searchPh:Hide(); searchClr:Show()
        end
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

    local listBox = CreateFrame("Frame", nil, box)
    listBox:SetPoint("TOPLEFT", filterBar, "BOTTOMLEFT", 0, -4)
    listBox:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 20)
    listBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    listBox:SetBackdropColor(0.022, 0.026, 0.036, 0.24)
    listBox:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)

    local statusFoot = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(statusFoot, "R", 11)
    statusFoot:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 4, 3)
    statusFoot:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -4, 3)
    statusFoot:SetJustifyH("LEFT")

    do
        local eb = CreateFrame("Frame", nil, listBox)
        eb:SetSize(360, 78)
        eb:SetPoint("CENTER", listBox, "CENTER", 0, 8)
        eb:Hide()
        local et = eb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        et:SetPoint("TOP", eb, "TOP", 0, -4)
        et:SetWidth(350)
        et:SetJustifyH("CENTER")
        PS.ApplyFont(et, "R", 12)
        et:SetText("|cff94a3b8По выбранным фильтрам ничего не найдено.|r")
        local rb = PS.MakeBtn(eb, 148, 24, "Сбросить фильтры", "dark")
        rb:SetPoint("BOTTOM", eb, "BOTTOM", 0, 4)
        rb:SetScript("OnClick", function()
            local fn = resetBtn and resetBtn.GetScript and resetBtn:GetScript("OnClick")
            if type(fn) == "function" then
                fn(resetBtn)
            end
        end)
        box._emptyBox = eb
    end

    local VIS = 10
    local ROW_H = 38
    local sf = PS.AttachScroll(listBox, VIS * ROW_H, ROW_H, VIS, function() box.RenderRows() end)
    sf:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)
    sf:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -4, 4)
    box.sf = sf

    for i = 1, VIS do
        local r = CreateTopRow(sf, i)
        r.tpBtn:SetScript("OnClick", function(btn)
            local d = btn:GetParent()._rowData
            if d and d.kind == "zone" then
                AP:SelectZoneInTalorian(d.zone.zoneId, d.zone.zoneName)
                AP:OpenTalorianUI()
            end
        end)
        if r.ejBtn and r.ejBtn.RegisterForClicks then
            r.ejBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        end
        r.ejBtn:SetScript("OnClick", function(btn, mouseBtn)
            local d = btn:GetParent()._rowData
            if not d then return end
            local diffF = tonumber(AP:GetSetting("diffFilter")) or 0
            if mouseBtn == "RightButton" and type(AP.OpenEncounterJournal) == "function" then
                if d.kind == "zone" then
                    AP:OpenEncounterJournal(d.zone.zoneId or d.zone.zoneName)
                elseif d.kind == "noreq" and d.item and d.item.isInstanceZone then
                    local tz = d.item.resolvedZone or d.item.primaryZone
                    if tz and tz > 0 then AP:OpenEncounterJournal(tz, d.item.itemId, d.item.diffMask) end
                end
                return
            end
            if d.kind == "zone" and type(AP.OpenInstanceItems) == "function" then
                AP:OpenInstanceItems(d.zone.zoneId or d.zone.zoneName, {
                    diffId = (diffF > 0) and diffF or nil,
                    query = d.matchedByItem and d.searchRaw or nil,
                    itemId = d.matchItemId,
                    status = d.matchedByItem and "all" or nil,
                })
            elseif d.kind == "noreq" and d.item and d.item.isInstanceZone and type(AP.OpenInstanceItems) == "function" then
                local tz = d.item.resolvedZone or d.item.primaryZone
                if tz and tz > 0 then
                    AP:OpenInstanceItems(tz, d.item.zoneName, {
                        itemId = d.item.itemId,
                        itemName = d.item.name,
                        status = "all",
                    })
                end
            end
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
                local tz = it.resolvedZone or it.primaryZone
                if it.isInstanceZone and tz and tz > 0 and type(AP.OpenInstanceItems) == "function" then
                    AP:OpenInstanceItems(tz, it.zoneName, {
                        itemId = it.itemId,
                        itemName = it.name,
                        status = "all",
                    })
                end
            elseif d.kind == "zone" then
                if mouseBtn == "RightButton" and AP:IsTalorianBridgeActive() then
                    AP:SelectZoneInTalorian(d.zone.zoneId, d.zone.zoneName)
                elseif type(AP.OpenInstanceItems) == "function" then
                    local diffF = tonumber(AP:GetSetting("diffFilter")) or 0
                    AP:OpenInstanceItems(d.zone.zoneId or d.zone.zoneName, {
                        diffId = (diffF > 0) and diffF or nil,
                        query = d.matchedByItem and d.searchRaw or nil,
                        itemId = d.matchItemId,
                        status = d.matchedByItem and "all" or nil,
                    })
                end
            end
        end)

        r:SetScript("OnEnter", function(self)
            local d = self._rowData
            if not d then return end
            PS.AnchorSideTooltip(GameTooltip, self, mainFrame)
            if d.kind == "zone" then
                local z = d.zone
                local zCol = z.isRaid and "|cffff8000" or "|cff38bdf8"
                local eraTxt = (z.exp == 3 and "WotLK") or (z.exp == 2 and "TBC") or (z.exp == 1 and "Classic") or ""
                local pct = (z.totalPool and z.totalPool > 0) and math.floor(((z.completedCount or 0) / z.totalPool) * 100 + 0.5) or 0
                GameTooltip:SetText(zCol .. (z.zoneName or "?") .. "|r")
                local metaLeft = (z.isRaid and "Рейд" or "Подземелье")
                    .. (eraTxt ~= "" and (" - " .. eraTxt) or "")
                    .. string.format("  |cffe2e8f0%d%%|r |cff94a3b8(%d/%d)|r", pct, z.completedCount or 0, z.totalPool or 0)
                local cdRight = z.isLocked and "|cfff87171Есть КД|r" or "|cff4ade80Свободно (без КД)|r"
                GameTooltip:AddDoubleLine(metaLeft, cdRight, 0.78, 0.83, 0.90, 1, 1, 1)

                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine("Новых вещей", string.format("|cff4ade80%d|r  |cff94a3b8(сразу +%d, макс +%d стат)|r",
                    z.newCount or 0, z.newImmediateStats or 0, z.newMaxStats or 0), 0.78, 0.82, 0.88, 1, 1, 1)
                GameTooltip:AddDoubleLine("До Титана 90%", string.format("|cfffbbf24%d ковка|r  |cff94a3b8(ост. +%d стат)|r",
                    z.forgeCount or 0, z.forgeRemainStats or 0), 0.78, 0.82, 0.88, 1, 1, 1)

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
                            local statS = ((df.remainStats or 0) >= 1000) and string.format("+%.1fк", (df.remainStats or 0) / 1000) or ("+" .. tostring(df.remainStats or 0))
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
                if AP:IsTalorianBridgeActive() then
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
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)

        box.rows[i] = r
    end

    function box.RenderRows()
        local off = sf.offset or 0
        local talActive = AP:IsTalorianBridgeActive()
        local topMode = AP:GetSetting("topMode")
        local diffF = tonumber(AP:GetSetting("diffFilter")) or 0
        for i = 1, VIS do
            RenderTopRow(box.rows[i], off + i, box.data[off + i], topMode, diffF, talActive)
        end
    end

    function box.RefreshData()
        local topMode = AP:GetSetting("topMode")
        local scope = AP:GetSetting("scope")
        local kindF = AP:GetSetting("kindFilter")
        local eraF = AP:GetSetting("eraFilter")
        local diffF = tonumber(AP:GetSetting("diffFilter")) or 0
        local onlyUnl = AP:GetSetting("onlyUnlocked") == true
        local exclHeavy = AP:GetSetting("excludeHeavyQuests") ~= false
        local sortBy = AP:GetSetting("sortBy")

        if topMode ~= "noreq" and kindF == "World" then
            kindF = "All"
        end
        if kindF == "Dungeon" and diffF > 2 then
            diffF = 0
            AP:SetSetting("diffFilter", 0)
        end

        local gift = AP:GetActiveDailyGift(false)
        if not AP._wedAutoApplied and AP:GetSetting("wedAuto") ~= false and gift.isWednesday then
            AP._wedAutoApplied = true
            if topMode == "new" then
                topMode = "wednesday"
                AP._runtimeTopMode = "wednesday"
            end
        elseif AP._runtimeTopMode and gift.isWednesday and topMode == "new" then
            topMode = AP._runtimeTopMode
        elseif not gift.isWednesday then
            AP._runtimeTopMode = nil
        end

        for key, b in pairs(modeBtns) do
            if key == "wednesday" and gift.isWednesday and topMode ~= "wednesday" then
                PS.PaintBtn(b, "green")
            else
                PS.PaintBtn(b, (topMode == key) and "gold" or "dark")
            end
        end
        scopeBtn.label:SetText((scope == "account") and "Аккаунт" or "Персонаж")
        PS.PaintBtn(scopeBtn, (scope == "account") and "gold" or "dark")

        local kLabels = { All = "Все", Raid = "Рейды", Dungeon = "Данжи", World = "Мир/Кв" }
        kindBtn.label:SetText("Тип: " .. (kLabels[kindF] or "Все"))
        PS.PaintBtn(kindBtn, (kindF ~= "All") and "gold" or "dark")
        eraBtn.label:SetText("Эра: " .. (ERA_LABELS[eraF] or "Все"))
        PS.PaintBtn(eraBtn, (eraF ~= "All") and "gold" or "dark")
        PS.PaintBtn(cdBtn, onlyUnl and "green" or "dark")
        PS.PaintBtn(hqBtn, exclHeavy and "green" or "dark")
        sortBtn.label:SetText("Сорт: " .. (sortBy == "count" and "Кол-во" or (sortBy == "stats" and "Статы" or "Рейтинг")))

        if topMode == "noreq" then
            diffBtn:Hide()
            locBtn:Show()
            locBtn.label:SetText("Локация: " .. tostring(box.locLabel or "Все"))
            PS.PaintBtn(locBtn, (box.locMode ~= "ALL") and "gold" or "dark")
        else
            locBtn:Hide()
            if locMenu then locMenu:Hide() end
            diffBtn:Show()
            diffBtn.label:SetText("Слож.: " .. FormatTopDiffLabel(diffF, kindF))
            PS.PaintBtn(diffBtn, (diffF > 0) and "gold" or "dark")
        end

        local lockedMap = AP:GetLockedZonesMap()
        local isRaidOpt = nil
        if kindF == "Raid" then
            isRaidOpt = true
        elseif kindF == "Dungeon" then
            isRaidOpt = false
        end
        local expOpt = ERA_EXP[eraF]
        local searchQ = (box.searchQuery and box.searchQuery ~= "") and AP.Norm(box.searchQuery) or nil
        local rows = {}
        local zoneCounts = {}

        if topMode == "noreq" then
            local nr = AP:GetNoReqLevelItems({
                scope = scope, exp = expOpt, isRaid = isRaidOpt,
                onlyWorld = (kindF == "World"),
                lockedZones = lockedMap, unlockedOnly = onlyUnl,
                excludeHeavyQuests = exclHeavy,
            })
            local allItems = {}
            for _, it in ipairs(nr.newItems or {}) do
                it.totalRemainStats = it.maxStatsGain or math.floor((it.coreStatsSum or 0) * ((it.remainPct or 90) / 100) + 0.5)
                table.insert(allItems, it)
            end
            for _, it in ipairs(nr.forgeItems or {}) do
                it.totalRemainStats = math.floor((it.coreStatsSum or 0) * ((it.remainPct or 0) / 100) + 0.5)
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
                if pass and searchQ and searchQ ~= "" then
                    local ni = AP.Norm(it.name or "")
                    local nz = AP.Norm(it.zoneName or "")
                    if not (ni:find(searchQ, 1, true) or nz:find(searchQ, 1, true)) then
                        pass = false
                    end
                end
                if pass then
                    table.insert(rows, { kind = "noreq", item = it })
                end
            end
            if sortBy == "count" then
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
            local fltNote = (eraF ~= "All" and (" | Эра: " .. eraF) or "")
                .. (kindF ~= "All" and (" | Тип: " .. (kLabels[kindF] or kindF)) or "")
                .. (box.locMode ~= "ALL" and (" | Лок: " .. tostring(box.locLabel or "")) or "")
            statusFoot:SetText(string.format("|cffb0a080Без треб. ур. (req<=1):|r Показано: |cffffffff%d|r (из %d) | Завершено: %d%s",
                #rows, #allItems, nr.completedCount or 0, fltNote))
        else
            local list = AP:GetRecommendations({
                mode = topMode, scope = scope, onlyInstances = true,
                isRaid = isRaidOpt, exp = expOpt,
                diffId = (diffF > 0) and diffF or nil,
                lockedZones = lockedMap, unlockedOnly = onlyUnl,
                excludeHeavyQuests = exclHeavy, limit = 80,
            })
            if sortBy == "count" then
                table.sort(list, function(a, b)
                    local ca = (topMode == "forge") and (a.forgeCount or 0) or ((a.newCount or 0) + (a.forgeCount or 0))
                    local cb = (topMode == "forge") and (b.forgeCount or 0) or ((b.newCount or 0) + (b.forgeCount or 0))
                    if ca ~= cb then return ca > cb end
                    return (a.totalRemainStats or 0) > (b.totalRemainStats or 0)
                end)
            elseif sortBy == "stats" then
                table.sort(list, function(a, b)
                    local sa = (topMode == "forge") and (a.forgeRemainStats or 0)
                        or ((topMode == "wednesday") and (a.totalRemainStats or 0) or (a.newMaxStats or 0))
                    local sb = (topMode == "forge") and (b.forgeRemainStats or 0)
                        or ((topMode == "wednesday") and (b.totalRemainStats or 0) or (b.newMaxStats or 0))
                    if sa ~= sb then return sa > sb end
                    return (a.newCount or 0) > (b.newCount or 0)
                end)
            end
            local owned = AP:GetOwnedUpgradeCandidates()
            local ownedByZone = {}
            for _, oit in ipairs(owned) do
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
                local pass = true
                if diffF > 0 and z.maxDiffs and diffF > z.maxDiffs then
                    pass = false
                end
                local matchedByItem, matchCount, matchItemName, matchItemId = false, 0, nil, nil
                if pass and searchQ and searchQ ~= "" then
                    local zHit = AP.Norm(z.zoneName or ""):find(searchQ, 1, true) ~= nil
                    local mInfo = FindZoneMatchingItems(z.zoneId, searchQ, diffF, scope)
                    if mInfo and (mInfo.count or 0) > 0 then
                        matchCount = mInfo.count
                        matchItemName = mInfo.firstName
                        matchItemId = mInfo.firstId
                        if not zHit then
                            matchedByItem = true
                        end
                    elseif not zHit then
                        pass = false
                    end
                end
                if pass then
                    local ol = ownedByZone[z.zoneId]
                    table.insert(rows, {
                        kind = "zone", zone = z, ownedList = ol, ownedCount = ol and #ol or 0,
                        matchedByItem = matchedByItem, matchCount = matchCount,
                        matchItemName = matchItemName, matchItemId = matchItemId,
                        searchRaw = box.searchQuery,
                    })
                end
            end
            local lockedCnt = 0
            for _, r in ipairs(rows) do if r.zone.isLocked then lockedCnt = lockedCnt + 1 end end
        local diffNote = (diffF > 0) and ("  |cff475569-|r  Слож.: " .. FormatTopDiffLabel(diffF, kindF)) or ""
        statusFoot:SetText(string.format("|cff94a3b8Найдено инстов: %d|r (с КД: %d)%s  |cff475569-|r  ЛКМ: Вещи инста%s",
            #rows, lockedCnt, diffNote, AP:IsTalorianBridgeActive() and "  |  ПКМ / ТП: Талориан" or ""))
    end

    local sortedZones = {}
    for _, ze in pairs(zoneCounts) do table.insert(sortedZones, ze) end
    table.sort(sortedZones, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return (a.name or "") < (b.name or "")
    end)
    box.lastZones = sortedZones

    box.data = rows
    sf:SetTotal(#rows, false)
    if box._emptyBox then
        if #rows == 0 then box._emptyBox:Show() else box._emptyBox:Hide() end
    end
end

    box:SetScript("OnHide", function()
        if locMenu then locMenu:Hide() end
    end)

    return box
end

-- Вкладка 2: Обзор и Дары
local function BuildSummaryTab(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetAllPoints(parent)

    local function MakeCard(x, y, w, h, title)
        local c = CreateFrame("Frame", nil, box)
        c:SetPoint("TOPLEFT", box, "TOPLEFT", x, y)
        c:SetSize(w, h)
        c:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        c:SetBackdropColor(0.025, 0.030, 0.042, 0.36)
        c:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)
        local hd = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        hd:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -8)
        hd:SetText("|cffffd200" .. title .. "|r")
        PS.ApplyFont(hd, "H", 13.5)
        local dv = c:CreateTexture(nil, "ARTWORK")
        dv:SetTexture("Interface\\Buttons\\WHITE8X8")
        dv:SetVertexColor(0.62, 0.52, 0.28, 0.16)
        dv:SetHeight(1)
        dv:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -25)
        dv:SetPoint("TOPRIGHT", c, "TOPRIGHT", -10, -25)
        c.body = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(c.body, "R", 11.5)
        c.body:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -31)
        c.body:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -10, 34)
        c.body:SetJustifyH("LEFT")
        c.body:SetJustifyV("TOP")
        if c.body.SetSpacing then c.body:SetSpacing(3.5) end
        return c
    end

    local c1 = MakeCard(0, 0, 368, 224, "Прогресс, Вехи и Талориан")
    local c2 = MakeCard(376, 0, 368, 224, "Бонус дня, Опыт и Пыль")
    if c2.body and c2.body.SetSpacing then c2.body:SetSpacing(2.0) end
    local c3 = MakeCard(0, -232, 368, 212, "Доп. уровень, Спек и Помощники")
    local c4 = MakeCard(376, -232, 368, 212, "Бонусы статов от поглощения")
    if c4.body then
        c4.body:ClearAllPoints()
        c4.body:SetPoint("TOPLEFT", c4, "TOPLEFT", 10, -31)
        c4.body:SetPoint("BOTTOMRIGHT", c4, "BOTTOMRIGHT", -10, 8)
    end
    box._c1 = c1
    box._c3 = c3
    box._c4 = c4

    local cardDefs = {
        { key = "blkSumCatalog", card = c1 },
        { key = "blkSumGiftsDust", card = c2 },
        { key = "blkSumParagonAuto", card = c3 },
        { key = "blkSumStats", card = c4 },
    }
    local emptyTxt = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(emptyTxt, "R", 12)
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

    local xpHelpBtn = PS.MakeBtn(c2, 118, 18, "Как идет опыт?", "dark")
    PS.AttachBtnIcon(xpHelpBtn, "ii_faq", "Interface\\Icons\\INV_Misc_QuestionMark", 12)
    xpHelpBtn:SetPoint("TOPRIGHT", c2, "TOPRIGHT", -8, -7)
    local function EnsureXPHelpFrame()
        local hf = _G.AP_XPHelpFrame
        if hf then return hf end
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

        hf.title = hf:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        hf.title:SetPoint("TOPLEFT", hf, "TOPLEFT", 16, -12)
        hf.title:SetText("|cffffd200Как складывается опыт на сервере (WoW Prime)|r")
        PS.ApplyFont(hf.title, "H", 14.5)

        local closeBtn = CreateFrame("Button", nil, hf)
        closeBtn:SetSize(20, 20)
        closeBtn:SetPoint("TOPRIGHT", hf, "TOPRIGHT", -6, -5)
        PS.StyleClose(closeBtn, 20)
        closeBtn:SetScript("OnClick", function()
            hf.pinned = false
            hf:Hide()
        end)
        hf.closeBtn = closeBtn

        hf.body = hf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hf.body:SetPoint("TOPLEFT", hf, "TOPLEFT", 12, -48)
        hf.body:SetWidth(462)
        hf.body:SetJustifyH("LEFT")
        hf.body:SetJustifyV("TOP")
        PS.ApplyFont(hf.body, "R", 11.5)
        if hf.body.SetSpacing then hf.body:SetSpacing(2) end

        hf.foot = hf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hf.foot:SetPoint("BOTTOMLEFT", hf, "BOTTOMLEFT", 12, 8)
        hf.foot:SetPoint("BOTTOMRIGHT", hf, "BOTTOMRIGHT", -12, 8)
        hf.foot:SetJustifyH("LEFT")
        PS.ApplyFont(hf.foot, "R", 11)
        hf.foot:SetText("|cff94a3b8ЛКМ по кнопке: закрепить/открепить окно | Перетаскивание: за шапку|r")

        local function HideXPHelpOnParentClose()
            hf.pinned = false
            hf:Hide()
        end
        if AttuneParserFrame and AttuneParserFrame.HookScript then
            AttuneParserFrame:HookScript("OnHide", HideXPHelpOnParentClose)
        end
        if c2 and c2.HookScript then
            c2:HookScript("OnHide", HideXPHelpOnParentClose)
        end
        hf:SetScript("OnHide", function(self)
            self.pinned = false
        end)
        return hf
    end
    local function BuildXPHelpText()
        local px = (type(AP.GetParagonXPBreakdown) == "function") and AP:GetParagonXPBreakdown() or {}
        local eq = (type(AP.GetEquippedAttuneProgress) == "function") and AP:GetEquippedAttuneProgress() or {}
        local fmt = (type(AP.FormatMult) == "function") and AP.FormatMult or function(m) return tostring(m or 1) end
        local lines = {}

        local dlvlNote = "вне сложного данжа"
        if (px.paragonDlvl or 0) > 0 then
            dlvlNote = string.format("%s (чат +%d%%, Paragon dlvlBonus +%d%%)",
                px.paragonDlvlName or ("#" .. tostring(px.paragonDlvl)),
                px.paragonDlvlChatBonus or 0,
                px.paragonDlvlBonus or 0)
        end
        local mapNote = ((px.paragonMapXP or 100) ~= 100) and string.format(", карта x%s", fmt((px.paragonMapXP or 100) / 100)) or ""
        local gAttStr = (eq.guildKnown == false) and "?" or string.format("+%d%%", eq.guildPct or 0)
        table.insert(lines, string.format(
            "|cffffd200Сейчас на персонаже:|r  Поглощение: |cff40ff40x%s|r (Гильдия %s%s%s) | Paragon (мобы): |cff38bdf8x%s|r (%s%s%s)",
            fmt(eq.xpMult or 1), gAttStr,
            eq.isSaturday and ", Дар Сб +100%" or "",
            eq.hasElixir and ", Эликс. погл. +100%" or "",
            fmt(px.paragonMobMult or 1),
            px.paragonX2Active and ("x2: " .. tostring(px.paragonX2Source or "бафф")) or "без x2",
            (px.paragonPerkPts and px.paragonPerkPts > 0) and (", перк +" .. fmt(px.paragonPerkPct or 0) .. "%") or "",
            mapNote
        ))
        table.insert(lines, "Активная сложность инста: |cffffffff" .. dlvlNote .. "|r")
        if px.paragonX2Wasted then
            table.insert(lines, "|cffff6060Внимание: активно несколько x2 (" .. table.concat(px.paragonX2Sources or {}, " + ") .. ") - лишний бафф не дает x4!|r")
        end

        table.insert(lines, "")
        table.insert(lines, "|cff40ff401. Опыт вещей (Поглощение):|r")
        table.insert(lines, "  Формула: (1 + Дар Субботы [+1] + Эликсир [+1]) x (1 + Гильдия +5/10/25%)")
        table.insert(lines, "  * Дар Субботы (900206) и Эликсир поглощения (900210) складываются (до x3), затем умножаются на бонус гильдии = до |cff40ff40x3.75|r.")
        table.insert(lines, "  * Базовый опыт: обычный квест 100, групповой 200, квест данжа 350, моб в мире = уровень/2 (40 для 80 ур.). Идет сразу всем надетым вещам (нужно 0.24 x ilvl^2).")
        table.insert(lines, "  * Вещи для 80 ур. (кроме стартовых) не качаются на мобах в мире - ходите с ними по инстам и квестам.")
        table.insert(lines, "  * |cffff6060НЕ влияют|r на поглощение: Эликсир двойного опыта, Дар Воскресенья, Праздник опыта, Благословение новичка, перк Paragon и сложность данжа.")

        table.insert(lines, "")
        table.insert(lines, "|cff38bdf82. Дополнительный уровень (Paragon):|r")
        table.insert(lines, "  * Бонусы x2 |cffff6060НЕ складываются|r (работает только один x2): Эликсир двойного опыта (900211), Дар Воскресенья (900207), Праздник опыта (Сб), Благословение новичка (1040174, до 100 ур.).")
        table.insert(lines, "  * За убийство существ множители перемножаются: (x2 или x1) x (1 + перк «Опыт Paragon» до +25%) x (1 + бонус сложности) x коэф. зоны (напр. Наксрамас x0.5).")
        table.insert(lines, "  * На ExtraLevel-мирах у Луизы есть бафф «Опытный максималист» (+10% за каждые 200 ур., до 100 стаков).")

        table.insert(lines, "")
        table.insert(lines, "|cffff9f403. Дополнительная сложность инстов ([Сложность]):|r")
        table.insert(lines, "  |cff1eff001 Необычная:|r ваш урон -20%, лечение -15%, |cff40ff40опыт +30%|r | враги: HP x1.48, удар 18%/36%, крит +20%/+24%")
        table.insert(lines, "  |cffbb79e82 Эпическая:|r ваш урон -40%, укл/пар/бл -15, броня -15%, леч. -30%, |cff40ff40опыт +60%|r | враги: HP x2.18, удар 60%/120%, крит +33%/+40%")
        table.insert(lines, "  |cffff80003 Легендарная:|r ваш урон -60%, укл/пар/бл -40, броня -45%, леч. -50%, |cff40ff40опыт +120%|r | враги: HP x2.96, удар 90%/180%, крит +42%/+50%")
        table.insert(lines, "  |cff00ffcc4 Титаническая:|r ваш урон -75%, укл/пар/бл -75, броня -65%, леч. -80%, |cff40ff40опыт +200%|r | враги: HP x3.80, удар 118%/236%, крит +48%/+57.6%")
        table.insert(lines, "  * Точный бонус Paragon для текущей сложности аддон получает напрямую с сервера.")

        table.insert(lines, "")
        table.insert(lines, "|cffffd2004. Обычный опыт (1-80) и гильдия:|r")
        table.insert(lines, "  * «Опытность» (+5/10/15/25%) ускоряет прокачку 1-80 и удваивается Эликсиром двойного опыта (900211).")
        table.insert(lines, "  * «Единство гильдии» (+5/10%) ускоряет только опыт гильдии (на 75+: +40/+80/+200 за моба/элиту/босса).")
        return table.concat(lines, "\n")
    end
    local function ShowXPHelp(anchor, pinMode)
        local hf = EnsureXPHelpFrame()
        if pinMode then
            if hf:IsShown() and hf.pinned then
                hf.pinned = false
                hf:Hide()
                return
            end
            hf.pinned = true
        end
        hf.body:SetText(BuildXPHelpText())
        if hf.body.GetStringHeight then
            local h = math.max(360, math.min(600, (hf.body:GetStringHeight() or 460) + 64))
            hf:SetHeight(h)
        end
        if pinMode or not hf:IsShown() then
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
    xpHelpBtn:SetScript("OnLeave", function()
        local hf = _G.AP_XPHelpFrame
        if hf and not hf.pinned then hf:Hide() end
    end)
    xpHelpBtn:SetScript("OnClick", function(self)
        ShowXPHelp(self, true)
    end)
    c2._xpHelpBtn = xpHelpBtn
    box._c2 = c2
    box._c3 = c3

    local claimBtn2 = PS.MakeBtn(c1, 134, 22, "Забрать вехи", "green")
    PS.AttachBtnIcon(claimBtn2, "ii_perks", "Interface\\Icons\\Achievement_General_StayClassy", 13)
    claimBtn2:SetPoint("BOTTOMLEFT", c1, "BOTTOMLEFT", 10, 6)
    claimBtn2:SetScript("OnClick", function()
        AP:ClaimAllMilestones()
        AP.After(0.6, function() box.RefreshData() end, "ap_ui_claim2")
    end)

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
    bagumBtn:SetScript("OnClick", function()
        local st = AP:GetForgeMaterialStock()
        if not (st.bagumOpen and st.bagumDustEnabled) then return end
        if (st.legDirectToTit or 0) > 0 then
            AP:ExchangeBagum(0, 6, 1)
        elseif (st.epicToLeg or 0) > 0 then
            AP:ExchangeBagum(0, 5, 1)
        elseif (st.triToFrost or 0) > 0 then
            AP:ExchangeBagum(0, 3, 1)
        end
    end)
    bagumBtn:SetScript("OnEnter", function(self)
        local st = AP:GetForgeMaterialStock()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Быстрый обмен ресурсов|r")
        GameTooltip:AddLine("ЛКМ: обменять 1 шт. (Пылающая -> Астральная, Мерцающая -> Пылающая или Триумф -> Лед).", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine(string.format("Курс пыли: %d:1 и %d:1 | Комиссия: %d зол. за крафт.", st.rate1 or 3, st.rate2 or 3, math.floor((st.bagumFeeCopper or 1000000) / 10000)), 0.85, 0.85, 0.85)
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

        c1.body:SetText(string.format(
            "%s  |cffffffff%d / %d|r (%d%%)\nПоглощено аккаунтом: |cff4ade80%d|r  |  Героем: |cff38bdf8%d|r\n\nВехи: всего |cffffffff%d|r  |  Наград ждет: %s%d|r%s\n\nПроверка базы: %s (%d/%d)\nТалориан: %s",
            catLbl, cat.doneBase or 0, cat.totalBase or 0, cat.pctBase or 0,
            cat.acc or 0, cat.hero or 0,
            ms.done or 0,
            (ms.claimable or 0) > 0 and "|cff4ade80" or "|cff94a3b8", ms.claimable or 0,
            ms.nextNeed and string.format("\nСледующая веха на %d (ост. %d)", ms.nextNeed, ms.nextRemain or 0) or "",
            active and "идет" or "готова", done or 0, tot or 0,
            talTxt
        ))
        if (ms.claimable or 0) > 0 then
            PS.PaintBtn(claimBtn2, "green")
        else
            PS.PaintBtn(claimBtn2, "gray")
        end

        local g = AP:GetActiveDailyGift(false)
        local st = AP:GetForgeMaterialStock()
        local eq = AP:GetEquippedAttuneProgress()
        local px = (type(AP.GetParagonXPBreakdown) == "function") and AP:GetParagonXPBreakdown() or {
            attuneMult = eq.xpMult or 1,
            paragonMobMult = 1,
            paragonX2Active = false,
            paragonX2Sources = {},
        }
        local fmtMult = (type(AP.FormatMult) == "function") and AP.FormatMult or function(m) return tostring(m or 1) end
        local craftFeeG = math.floor((st.bagumTitCostCopper or 0) / 10000)
        local rbNote = st.rbActive and string.format(" (Банк ресурсов: %d/%d)", st.rbUsed or 0, st.rbMax or 0) or ""
        local guildStr = (eq.guildKnown == false) and "?" or string.format("+%d%%", eq.guildPct or 0)
        local attParts = {}
        if g.isSaturday then table.insert(attParts, "Дар Сб +100%") end
        if g.hasElixir then table.insert(attParts, "Эликс. погл. +100%") end
        table.insert(attParts, "Гильдия " .. guildStr)
        local parParts = {}
        if px.paragonX2Active then
            table.insert(parParts, "|cff40ff40x2:|r " .. tostring(px.paragonX2Source or "бафф"))
        else
            table.insert(parParts, "без x2")
        end
        if px.paragonPerkPts and px.paragonPerkPts > 0 then
            table.insert(parParts, string.format("перк +%s%%", fmtMult(px.paragonPerkPct or 0)))
        end
        if (px.paragonDlvlBonus or 0) > 0 then
            table.insert(parParts, string.format("%s +%d%%", px.paragonDlvlName or "сложн.", px.paragonDlvlBonus))
        end
        if (px.paragonMapXP or 100) ~= 100 then
            table.insert(parParts, string.format("карта x%s", fmtMult((px.paragonMapXP or 100) / 100)))
        end
        if (px.guildExpPct or 0) > 0 then
            table.insert(parParts, string.format("оп. ги +%d%%", px.guildExpPct))
        end
        if px.paragonX2Wasted then
            table.insert(parParts, "|cffff6060x2 не стак.|r")
        end
        local wlNote = ""
        if eq.worldLocked80 then
            local wlN = tonumber(eq.worldLocked80Count) or 0
            wlNote = (wlN > 0)
                and string.format(" | |cffff9f43%d вещ. 80 ур.: только кв./данжи|r", wlN)
                or " | |cffff9f43вещи 80 ур.: только кв./данжи|r"
        end
        local eqLine = ((eq.count or 0) > 0)
            and (string.format("Прокачка надетых (%d шт.): ~%d обычн. кв. или %d в данже", eq.count or 0, eq.questsToFinishAllNormal or 0, eq.questsToFinishAllDungeon or 0) .. wlNote)
            or "|cff94a3b8Надетые: все поглощены на 100% (в текущем тире ковки)|r"
        c2.body:SetText(string.format(
            "Бонус дня: %s\n%s\nОпыт поглощения: |cff4ade80x%s|r (%s)\nОпыт Paragon (мобы): |cff38bdf8x%s|r (%s)\nПыль (обмен %d:1 / %d:1)%s:\n  Мерц. |cffc084fc%d|r (+%d Пыл.) | Пыл. |cffff8000%d|r (+%d Астр.) | Астр. |cff38bdf8%d|r\n  На Титан: |cff4ade80%d|r (%d зол.) | Сундуки: %d | Лед: %d (+%d)\n%s",
            g.active and ("|cffa855f7" .. (g.name or "Бонус") .. "|r (" .. (g.remText or "?") .. ")") or "|cff94a3b8нет|r",
            (g.desc and g.desc ~= "") and ("|cffb0a080" .. g.desc .. "|r") or (g.active and "|cff94a3b8Наведите на бафф дня у миникарты для подробностей|r" or "|cff94a3b8Бафф дня пока не активен|r"),
            fmtMult(eq.xpMult or 1), table.concat(attParts, ", "),
            fmtMult(px.paragonMobMult or 1), table.concat(parParts, ", "),
            st.rate1 or 3, st.rate2 or 3, rbNote,
            st.dustEpic or 0, st.epicToLeg or 0, st.dustLeg or 0, st.legToTit or 0,
            st.dustTit or 0, st.totalTitPotential or 0, craftFeeG,
            st.titanBoxes or 0, st.frostEmblem or 0, st.frostFromLowerEmblems or 0,
            eqLine
        ))
        if st.bagumOpen and st.bagumDustEnabled and ((st.legDirectToTit or 0) > 0 or (st.epicToLeg or 0) > 0 or (st.triToFrost or 0) > 0) then
            if (st.legDirectToTit or 0) > 0 then
                bagumBtn.label:SetText("Обмен: +1 Астральная")
            elseif (st.epicToLeg or 0) > 0 then
                bagumBtn.label:SetText("Обмен: +1 Пылающая")
            else
                bagumBtn.label:SetText("Обмен: +1 Лед")
            end
            bagumBtn:Show()
        else
            bagumBtn:Hide()
        end

        local par = AP:GetParagonInfo()
        local sp = AP:GetPlayerSpecInfo()
        local as = AP:GetAutoSwapSummary()
        local dsp = (type(AP.GetDisperseSummary) == "function") and AP:GetDisperseSummary() or {}
        local vt = (type(AP.GetMPlusVaultSummary) == "function") and AP:GetMPlusVaultSummary() or {}
        local mk = (type(AP.GetMKeySummary) == "function") and AP:GetMKeySummary() or { loaded = false }
        local vStr = (vt.quick == 1) and "|cff40ff40Награда!|r" or ((vt.quick == 2) and "получено" or "ожидание")
        if mk.loaded then
            if mk.chest then
                vStr = vStr .. " | |cff40ff40Ежедн. сундук!|r"
            elseif (mk.level or 0) > 0 then
                vStr = vStr .. string.format(" | ключ |cff38bdf8+%d|r", mk.level)
            end
        end
        c3.body:SetText(string.format(
            "Доп. уровень: |cfffbbf24ур. %d|r (%d / %d, %d%%)\nСпециализация: |cff38bdf8%s|r%s\nАвтопоглощение: %s  |  Вещи BoE: %s\nАвтопродажа дублей: %s  |  Черный список: |cfffbbf24%d|r\nРасщепление: навык %d  |  Осколки: %d  |  M+: %s",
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

    local topBar = CreateFrame("Frame", nil, box)
    topBar:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
    topBar:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, 0)
    topBar:SetHeight(32)
    topBar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    topBar:SetBackdropColor(0.032, 0.036, 0.048, 0.42)
    local tbLine = topBar:CreateTexture(nil, "BORDER")
    tbLine:SetHeight(1)
    tbLine:SetPoint("BOTTOMLEFT", 6, 0)
    tbLine:SetPoint("BOTTOMRIGHT", -6, 0)
    tbLine:SetTexture("Interface\\Buttons\\WHITE8X8")
    tbLine:SetVertexColor(0.62, 0.52, 0.28, 0.16)

    local wBtns = {}
    local filters = {
        { key = "all", label = "Все", w = 40, tip = "Все непоглощенные и недокованные вещи из всех источников." },
        { key = "bag", label = "Сумки", w = 54, tip = "Предметы, лежащие сейчас в ваших сумках." },
        { key = "petloot", label = "Сборщик", w = 66, tip = "Вещи в хранилище Кладбоши (Сборщика трофеев)." },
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
        b:SetScript("OnClick", function()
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
    listBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    listBox:SetBackdropColor(0.022, 0.026, 0.036, 0.24)
    listBox:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)

    local sparseHint = listBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sparseHint:SetPoint("BOTTOMLEFT", listBox, "BOTTOMLEFT", 16, 42)
    sparseHint:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -24, 42)
    sparseHint:SetJustifyH("CENTER")
    PS.ApplyFont(sparseHint, "R", 11.5)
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

    local sweepBtn = PS.MakeBtn(actBar, 174, 22, "Продать поглощенные", "dark")
    sweepBtn:SetPoint("TOPLEFT", actBar, "TOPLEFT", 0, 0)
    sweepBtn:SetScript("OnClick", function()
        local as = AP:GetAutoSwapSummary()
        if not as.unlocked then
            DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[AttuneParser]|r Автопродажа поглощенных не разблокирована на аккаунте.")
            return
        end
        if StaticPopupDialogs and StaticPopup_Show then
            StaticPopupDialogs["ATTUNEPARSER_SWEEP_NOW"] = {
                text = "Продать СЕЙЧАС поглощенные предметы выбранного качества?\n(надетые + сумки; заблокированные в ЧС не трогаются)",
                button1 = YES or "Да",
                button2 = NO or "Нет",
                timeout = 0,
                whileDead = 1,
                hideOnEscape = 1,
                OnAccept = function()
                    AP:SweepAbsorbedNow(true)
                end,
            }
            StaticPopup_Show("ATTUNEPARSER_SWEEP_NOW")
        else
            AP:SweepAbsorbedNow(true)
        end
    end)
    sweepBtn:SetScript("OnEnter", function(self)
        local as = AP:GetAutoSwapSummary()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Продажа поглощенных вещей|r")
        if as.unlocked then
            GameTooltip:AddLine("ЛКМ: запросить подтверждение и продать поглощенные дубли по настройкам фильтра (кроме вещей в ЧС).", 0.9, 0.9, 0.9, true)
        else
            GameTooltip:AddLine("Требует разблокировку автопродажи поглощенных на аккаунте.", 1, 0.5, 0.5, true)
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
            AP:ScanPetLootJunk(0)
        end
    end)
    junkBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Сборщик: расщепление лишнего|r")
        GameTooltip:AddLine("Сканирует хранилище Сборщика (при навыке 10 и Расщеплении эссенций) и предлагает расщепить уже поглощенное/неподходящее.", 0.9, 0.9, 0.9, true)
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

    local foot = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(foot, "R", 11)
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

        r.nameTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.nameTxt:SetPoint("LEFT", r.icBox, "RIGHT", 7, 0)
        r.nameTxt:SetSize(292, 16)
        r.nameTxt:SetJustifyH("LEFT")
        PS.ApplyFont(r.nameTxt, "B", 12.5)
        if r.nameTxt.SetWordWrap then r.nameTxt:SetWordWrap(false) end

        r.locTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.locTxt:SetPoint("LEFT", r.nameTxt, "RIGHT", 6, 0)
        r.locTxt:SetSize(84, 16)
        r.locTxt:SetJustifyH("LEFT")
        PS.ApplyFont(r.locTxt, "R", 11.5)
        if r.locTxt.SetWordWrap then r.locTxt:SetWordWrap(false) end

        r.tierTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.tierTxt:SetPoint("LEFT", r.locTxt, "RIGHT", 6, 0)
        r.tierTxt:SetSize(166, 16)
        r.tierTxt:SetJustifyH("LEFT")
        PS.ApplyFont(r.tierTxt, "R", 11.5)
        if r.tierTxt.SetWordWrap then r.tierTxt:SetWordWrap(false) end

        r.statTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.statTxt:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        r.statTxt:SetSize(88, 16)
        r.statTxt:SetJustifyH("RIGHT")
        PS.ApplyFont(r.statTxt, "B", 12)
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
                if AP:TakePetLootItem(it.dbId, it.count) then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff40ff40[AttuneParser]|r Запрошено забрать из Сборщика: " .. tostring(it.name or it.itemId))
                end
                return
            elseif IsAltKeyDown and IsAltKeyDown() and it.where == "itembank" and it.guid then
                if type(AP.TakeItemBankItem) == "function" and AP:TakeItemBankItem(it.guid) then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff40ff40[AttuneParser]|r Запрошено забрать из Банка вещей: " .. tostring(it.name or it.itemId))
                end
                return
            end
            if IsControlKeyDown() and it.itemId and type(DressUpItemLink) == "function" then
                local lnk = AP:GetItemHyperlink(it.itemId, it.link or it.sfx, it.name, it.quality)
                if lnk then pcall(DressUpItemLink, lnk) end
                return
            end
            if (IsShiftKeyDown() or (IsModifiedClick and IsModifiedClick("CHATLINK"))) and it.itemId then
                AP:InsertItemLink(it.itemId, it.link or it.sfx, it.name, it.quality)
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
        sf:SetTotal(#filtered, false)
        if sparseHint then
            if #filtered == 0 then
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
        sweepBtn.label:SetText(as.unlocked and "Продать поглощенные" or "Продать (замок)")
        local jRun = AP.petLootJunk and AP.petLootJunk.running
        if jRun then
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
        foot:SetText(string.format("|cff94a3b8Надеть сейчас: |cff4ade80%d|r (+%d стат)  |  Ковка: |cfffbbf24%d|r  |  Сборщик: %d  |  ЧС: %d  |cff64748b(ЛКМ: Вещи инста | ПКМ: в ЧС)|r",
            readyCnt, totGain, forgeCnt, petCnt, blCnt))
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

    local topBar = CreateFrame("Frame", nil, box)
    topBar:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
    topBar:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, 0)
    topBar:SetHeight(32)
    topBar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
    topBar:SetBackdropColor(0.032, 0.036, 0.048, 0.42)
    local tbLine = topBar:CreateTexture(nil, "BORDER")
    tbLine:SetHeight(1)
    tbLine:SetPoint("BOTTOMLEFT", 6, 0)
    tbLine:SetPoint("BOTTOMRIGHT", -6, 0)
    tbLine:SetTexture("Interface\\Buttons\\WHITE8X8")
    tbLine:SetVertexColor(0.62, 0.52, 0.28, 0.16)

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
                DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Все вещи выбранных комплектов уже в кэше.")
            end
            box.RefreshData()
        end
    end)

    local leftPane = CreateFrame("Frame", nil, box)
    leftPane:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 0, -4)
    leftPane:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 24)
    leftPane:SetWidth(272)
    leftPane:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    leftPane:SetBackdropColor(0.022, 0.026, 0.036, 0.28)
    leftPane:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)

    local rightPane = CreateFrame("Frame", nil, box)
    rightPane:SetPoint("TOPLEFT", leftPane, "TOPRIGHT", 8, 0)
    rightPane:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 24)
    rightPane:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    rightPane:SetBackdropColor(0.022, 0.026, 0.036, 0.28)
    rightPane:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)

    local rHdr = CreateFrame("Frame", nil, rightPane)
    rHdr:SetPoint("TOPLEFT", rightPane, "TOPLEFT", 6, -4)
    rHdr:SetPoint("TOPRIGHT", rightPane, "TOPRIGHT", -6, -4)
    rHdr:SetHeight(64)
    rHdr:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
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

    local rTitle = rHdr:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    PS.ApplyFont(rTitle, "H", 13.5)
    rTitle:SetPoint("TOPLEFT", rHdr, "TOPLEFT", 8, -5)
    rTitle:SetPoint("TOPRIGHT", rHdr, "TOPRIGHT", -8, -5)
    rTitle:SetJustifyH("LEFT")
    if rTitle.SetWordWrap then rTitle:SetWordWrap(false) end

    local rSub = rHdr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(rSub, "R", 11)
    rSub:SetPoint("TOPLEFT", rTitle, "BOTTOMLEFT", 0, -3)
    rSub:SetPoint("TOPRIGHT", rHdr, "TOPRIGHT", -8, -24)
    rSub:SetJustifyH("LEFT")
    if rSub.SetWordWrap then rSub:SetWordWrap(false) end

    local rCost = rHdr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(rCost, "R", 11)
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
            GameTooltip:AddLine("Откройте окно НПЦ Мор'Кел в Даларане, чтобы аддон автоматически сохранил актуальные серверные цены всех недостающих шагов.", 0.65, 0.72, 0.82, true)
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

    local foot = footBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(foot, "R", 11)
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

        r.tTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(r.tTxt, "B", 11.5)
        r.tTxt:SetPoint("TOPLEFT", r, "TOPLEFT", 7, -3)
        r.tTxt:SetPoint("TOPRIGHT", r, "TOPRIGHT", -56, -3)
        r.tTxt:SetJustifyH("LEFT")
        if r.tTxt.SetWordWrap then r.tTxt:SetWordWrap(false) end

        r.bTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(r.bTxt, "R", 11)
        r.bTxt:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 7, 3)
        r.bTxt:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -56, 3)
        r.bTxt:SetJustifyH("LEFT")
        if r.bTxt.SetWordWrap then r.bTxt:SetWordWrap(false) end

        r.cntTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(r.cntTxt, "B", 11.5)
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
        icBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        icBox:SetBackdropColor(0.02, 0.025, 0.035, 0.85)
        icBox:SetBackdropBorderColor(0.45, 0.48, 0.56, 0.22)
        local ic = icBox:CreateTexture(nil, "ARTWORK")
        ic:SetPoint("TOPLEFT", 2, -2)
        ic:SetPoint("BOTTOMRIGHT", -2, 2)
        ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.icBox = icBox
        r.ic = ic

        r.nameTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(r.nameTxt, "B", 12)
        r.nameTxt:SetPoint("TOPLEFT", icBox, "TOPRIGHT", 8, 2)
        r.nameTxt:SetPoint("TOPRIGHT", r, "TOPRIGHT", -8, -5)
        r.nameTxt:SetJustifyH("LEFT")
        if r.nameTxt.SetWordWrap then r.nameTxt:SetWordWrap(false) end

        r.progTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(r.progTxt, "R", 11)
        r.progTxt:SetPoint("TOPLEFT", r.nameTxt, "BOTTOMLEFT", 0, -3)
        r.progTxt:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        r.progTxt:SetHeight(14)
        r.progTxt:SetJustifyH("LEFT")
        if r.progTxt.SetWordWrap then r.progTxt:SetWordWrap(false) end

        r.ownTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(r.ownTxt, "R", 11)
        r.ownTxt:SetPoint("BOTTOMLEFT", icBox, "BOTTOMRIGHT", 8, -2)
        r.ownTxt:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        r.ownTxt:SetJustifyH("LEFT")
        if r.ownTxt.SetWordWrap then r.ownTxt:SetWordWrap(false) end

        r:SetScript("OnClick", function(self)
            local it = self._slot
            if not it then return end
            if IsControlKeyDown() and type(DressUpItemLink) == "function" then
                local lnk = AP:GetItemHyperlink(it.eid, nil, it.name, it.quality)
                if lnk then pcall(DressUpItemLink, lnk) end
            elseif IsShiftKeyDown() or (IsModifiedClick and IsModifiedClick("CHATLINK")) then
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
        foot:SetText(string.format("|cffb0a080Наборов: %d | 90%%: |cff40ff40%d/%d|r|cffb0a080 | До 90%%: |cffffd200+%d стат|r%s",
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

    local lHdr = leftCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    PS.ApplyFont(lHdr, "H", 13.5)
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

    local rHdr = rightCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    PS.ApplyFont(rHdr, "H", 13.5)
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
        local mark = chk:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        PS.ApplyFont(mark, "B", 11)
        mark:SetPoint("CENTER", 0, 0)
        local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(txt, "R", 12)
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
        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Позиция кнопки аукциона сброшена.")
    end)

    AddSetDiv(widGroup, -246)
    local preLbl = widGroup:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    PS.ApplyFont(preLbl, "B", 11)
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
        { "blkSrvAuto",        "События - Блок Автопоглощения/Продажи" },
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
    local wizardHint = leftCard:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    PS.ApplyFont(wizardHint, "R", 11)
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

    AddToggle(rightCard, 10, -38, 344, 22, "wedAuto", "Приоритет ковки по средам", "По средам (в день скидки на ковку) сразу открывает список недокованных вещей.")
    AddToggle(rightCard, 10, -62, 344, 22, "excludeHeavyQuests", "Скрывать долгие квест-цепочки", "Убирает из рейтинга подземелий предметы из слишком длинных квестовых цепочек.")
    AddToggle(rightCard, 10, -86, 344, 22, "autoWarmStats", "Тихая дозагрузка характеристик", "Плавно подгружает редкие вещи в фоне после входа в игру, чтобы интерфейс не тормозил.")

    AddSetDiv(rightCard, -112)
    local talHdr = rightCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    PS.ApplyFont(talHdr, "H", 13)
    talHdr:SetPoint("TOPLEFT", 12, -118)
    talHdr:SetText("|cffffd200Взаимодействие с питомцем Талориан|r")

    local talModeBtn = PS.MakeBtn(rightCard, 344, 22, "Режим Талориана: Авто", "dark")
    talModeBtn:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -138)
    talModeBtn:SetScript("OnClick", function()
        local cur = AP:GetSetting("talorianMode")
        AP:SetSetting("talorianMode", (cur == "off") and "auto" or "off")
        box.RefreshData()
    end)

    local talInfo = rightCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(talInfo, "R", 11)
    if talInfo.SetSpacing then talInfo:SetSpacing(2) end
    talInfo:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -165)
    talInfo:SetPoint("RIGHT", rightCard, "RIGHT", -12, 0)
    talInfo:SetJustifyH("LEFT")

    local testTalBtn = PS.MakeBtn(rightCard, 188, 22, "Открыть окно Талориана", "green")
    testTalBtn:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -228)
    testTalBtn:SetScript("OnClick", function() AP:OpenTalorianUI() end)

    AddSetDiv(rightCard, -256)
    local srvHdr = rightCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    PS.ApplyFont(srvHdr, "H", 13)
    srvHdr:SetPoint("TOPLEFT", 12, -262)
    srvHdr:SetText("|cffffd200Автопоглощение и автопродажа|r")

    local srvAutoBtn = PS.MakeBtn(rightCard, 206, 22, "Автопоглощение: ?", "dark")
    srvAutoBtn:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -282)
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

    local srvSellBtn = PS.MakeBtn(rightCard, 344, 22, "Автопродажа поглощенных: ?", "dark")
    srvSellBtn:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -308)
    srvSellBtn:SetScript("OnClick", function()
        local as = AP:GetAutoSwapSummary()
        if not as.unlocked then
            DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[AttuneParser]|r Автопродажа поглощенных не разблокирована на аккаунте.")
            return
        end
        AP:SetAutoSellActive(not (as.active == true))
        AP.After(0.25, function() box.RefreshData() end, "ap_ui_srv_ref")
    end)

    AddSetDiv(rightCard, -336)
    local infoHdr = rightCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    PS.ApplyFont(infoHdr, "H", 13)
    infoHdr:SetPoint("TOPLEFT", 12, -342)
    infoHdr:SetText("|cffffd200О проекте AttuneParser|r |cff38bdf8v" .. tostring(AP.VERSION) .. "|r")

    local verStatusFs = rightCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    PS.ApplyFont(verStatusFs, "B", 11)
    verStatusFs:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -12, -344)
    verStatusFs:SetJustifyH("RIGHT")
    verStatusFs:SetText("|cff4ade80Актуально|r")

    local ghLbl = rightCard:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    PS.ApplyFont(ghLbl, "R", 11)
    ghLbl:SetPoint("TOPLEFT", 12, -362)
    ghLbl:SetText("Ссылка на аддон (GitHub, Ctrl+C):")

    local ghUrl = tostring(AP.GITHUB_URL or "https://github.com/Soodoqie/AttuneParser")
    local ghEdit = CreateFrame("EditBox", "AttuneParserGithubLinkEditBox", rightCard)
    ghEdit:SetSize(256, 22)
    ghEdit:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -378)
    PS.StyleInput(ghEdit)
    PS.WireEditBox(ghEdit)
    PS.ApplyFont(ghEdit, "R", 11)
    if ghEdit.SetTextInsets then ghEdit:SetTextInsets(6, 6, 0, 0) end
    ghEdit:SetText(ghUrl)
    ghEdit:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
    if ghEdit.HookScript then
        ghEdit:HookScript("OnEditFocusGained", function(self) if self.HighlightText then self:HighlightText() end end)
    else
        ghEdit:SetScript("OnEditFocusGained", function(self) if self.HighlightText then self:HighlightText() end end)
    end
    ghEdit:SetScript("OnTextChanged", function(self)
        if self:GetText() ~= ghUrl then
            self:SetText(ghUrl)
            if self.HighlightText then self:HighlightText() end
        end
    end)
    ghEdit:SetScript("OnChar", function(self)
        self:SetText(ghUrl)
        if self.HighlightText then self:HighlightText() end
    end)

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
        GameTooltip:SetText("|cffffd200Ссылка на GitHub|r")
        GameTooltip:AddLine("Открывает отдельное окно с выделенной ссылкой на страницу аддона для удобного копирования (Ctrl+C).", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    ghOpenBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local ghHint = rightCard:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    PS.ApplyFont(ghHint, "R", 10.5)
    ghHint:SetPoint("BOTTOMLEFT", rightCard, "BOTTOMLEFT", 12, 8)
    ghHint:SetText("|cff8896a8Проверка версий идет в гильдии и группе (/ap ver).|r")

    function box.RefreshData()
        UpdateSubTabs()
        for _, fn in ipairs(updaters) do fn() end
        local side = AP:GetSetting("ejOverlaySide")
        ejSideBtn.label:SetText("Сторона оверлея Путеводителя: " .. (side == "LEFT" and "Слева" or "Справа"))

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
        talInfo:SetText(string.format(
            "Спутник Талориан: %s\nМодуль TalorianTP: %s\nАктивность связки: %s\n\nЕсли спутника нет, AttuneParser работает полностью автономно без ошибок и лишних кнопок.",
            petStr, modStr, linkStr
        ))
        if bridgeOn or talLoaded then
            testTalBtn:Show()
        else
            testTalBtn:Hide()
        end

        local as = AP:GetAutoSwapSummary()
        PS.PaintBtn(srvAutoBtn, as.on == true and "green" or "dark")
        srvAutoBtn.label:SetText("Автопоглощение: " .. (as.on == true and "ВКЛ" or "ВЫКЛ"))
        PS.PaintBtn(srvBoeBtn, as.boeAllowed == true and "green" or "dark")
        srvBoeBtn.label:SetText("BoE: " .. (as.boeAllowed == true and "ДА" or "НЕТ"))
        if as.unlocked then
            PS.PaintBtn(srvSellBtn, as.active and "green" or "dark")
            srvSellBtn.label:SetText("Автопродажа поглощенных: " .. (as.active and "ВКЛ" or "ВЫКЛ"))
        else
            PS.PaintBtn(srvSellBtn, "gray")
            srvSellBtn.label:SetText("Автопродажа: не разблокирована")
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

local function RaiseFrameFront(fr)
    if not fr then return end
    if type(fr.Raise) == "function" then pcall(fr.Raise, fr) end
    raiseQueue[fr] = true
    raiseDriver:Show()
end
AP.RaiseFrameFront = RaiseFrameFront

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

    local function ExtractSrcLine(eid)
        if type(AP.GetItemSources) ~= "function" then return nil end
        local ok, src = pcall(AP.GetItemSources, AP, eid)
        if not ok or type(src) ~= "table" or type(src.list) ~= "table" or #src.list == 0 then
            return nil
        end
        local first = src.list[1]
        local nm = (first.name and first.name ~= "") and first.name or nil
        if first.st == 4 then
            return "Квест: " .. (nm or ("#" .. tostring(first.smp or "")))
        elseif nm then
            local ch = (first.chance and first.chance > 0 and AP.FormatChance) and (" (" .. AP.FormatChance(first.chance) .. ")") or ""
            return nm .. ch
        end
        return "Добыча / сундуки инста"
    end

    local function CollectStandaloneZoneItems(zRec)
        local items = {}
        if not zRec or not zRec.zoneId then return items, nil end
        local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zRec.zoneId]) or zRec.zoneId
        local za = AP:GetZoneAnalysis(topId, { scope = "hero", diffId = st.diffId, excludeHeavyQuests = false })
        local poolSet = {}
        local staticList = AP.Data and AP.Data.ZoneItems and AP.Data.ZoneItems[topId]
        if staticList then
            for _, eid in ipairs(staticList) do poolSet[eid] = true end
        end
        local srvItems = AP.serverZoneItems and AP.serverZoneItems[topId]
        if srvItems then
            for eid in pairs(srvItems) do poolSet[eid] = true end
        end
        local zName = zRec.zoneName or (AP.Data and AP.Data.Zones and AP.Data.Zones[topId] and AP.Data.Zones[topId].name) or ""
        local rawQ = (st.query ~= "") and AP.Norm(st.query) or nil
        local zoneHit = rawQ and AP.Norm(zName):find(rawQ, 1, true) ~= nil
        local qNorm = (rawQ and not zoneHit) and rawQ or nil
        local basePct0 = (AP.TIER_PCT and AP.TIER_PCT[0]) or 20

        for eid in pairs(poolSet) do
            local usable = AP:CanHeroAbsorb(eid)
            if usable then
                local srv = srvItems and srvItems[eid]
                local sfx = (srv and srv.suffix) or 0
                local rec = AP.ParseItemRecord(eid)
                local dMask = (srv and srv.modeMask and srv.modeMask > 0 and srv.modeMask) or rec.diffMask or 0
                local diffOk = true
                if st.diffId and st.diffId > 0 and dMask > 0 then
                    local bitVal = 2 ^ (st.diffId - 1)
                    diffOk = (math.floor(dMask / bitVal) % 2) == 1
                end
                local ist = AP:GetItemServerStatus(eid, sfx)
                local doneTier = ist.doneTier or -1
                local curPct = ist.curPct or 0
                local remainPct = ist.remainPct or 0
                local maxPct = ist.maxPct or 90
                local isDone = ist.isCompleted == true
                local isNew = ist.isNew == true
                local needsForge = ist.needsForge == true
                if srv and srv.absorbed and doneTier < 0 then
                    doneTier = 0; curPct = basePct0; remainPct = math.max(0, maxPct - basePct0); isNew = false; needsForge = true; isDone = false
                end
                local cat = isDone and "done" or (needsForge and "forge" or "new")
                local passSt = diffOk and ((st.status == "all")
                    or (st.status == "need" and (cat == "new" or cat == "forge"))
                    or (cat == st.status))
                if passSt then
                    local _, coreSum = AP:GetItemStats(eid, sfx)
                    coreSum = coreSum or 0
                    local remStats = isDone and 0 or math.floor(coreSum * ((isNew and maxPct or remainPct) / 100) + 0.5)
                    local gNm, gLk, gQ, gIl, _, _, _, _, _, gIc = nil, nil, nil, nil, nil, nil, nil, nil, nil, nil
                    if type(GetItemInfo) == "function" then
                        gNm, gLk, gQ, gIl, _, _, _, _, _, gIc = GetItemInfo(eid)
                    end
                    local realG = (gNm and gNm ~= "" and not gNm:find("^Item_%d+$")) and gNm or nil
                    local iName = realG or (rec.name and rec.name ~= "" and rec.name) or gNm or ("Предмет #" .. eid)
                    local iLink
                    if sfx ~= 0 then
                        iLink = AP:GetItemHyperlink(eid, sfx, iName, gQ or rec.quality)
                    else
                        iLink = gLk or ("item:" .. eid .. ":0:0:0:0:0:0:0")
                    end
                    local iQual = gQ or rec.quality or 4
                    local iIlvl = (rec.ilvl and rec.ilvl > 0 and rec.ilvl) or gIl or 0
                    local iIcon = gIc or (type(GetItemIcon) == "function" and GetItemIcon(eid)) or "Interface\\Icons\\INV_Misc_QuestionMark"
                    local dTag = (AP.GetItemDiffTag) and AP:GetItemDiffTag(eid, topId, (srv and srv.modeMask) or rec.diffMask, false) or ""
                    local srcText = ExtractSrcLine(eid)
                    local hitQ = (not qNorm) or AP.Norm(iName .. " " .. (rec.name or "") .. " " .. (srcText or "") .. " " .. (dTag or "")):find(qNorm, 1, true) ~= nil
                    if hitQ then
                        table.insert(items, {
                            id = eid, sfx = sfx, zoneId = topId, name = iName, link = iLink,
                            quality = iQual, ilvl = iIlvl, icon = iIcon, diffTag = dTag,
                            cat = cat, doneTier = doneTier, curPct = curPct, remainPct = remainPct,
                            coreStats = coreSum, remainStats = remStats, srcText = srcText,
                        })
                    end
                end
            end
        end

        local rank = { new = 1, forge = 2, done = 3 }
        table.sort(items, function(a, b)
            local ra, rb = rank[a.cat] or 9, rank[b.cat] or 9
            if ra ~= rb then return ra < rb end
            if a.remainStats ~= b.remainStats then return a.remainStats > b.remainStats end
            if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end
            return (a.name or "") < (b.name or "")
        end)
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
                local pct = (tot > 0) and math.floor((done / tot) * 100 + 0.5) or 0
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
                r.itemData = it
                r.icon:SetTexture(it.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
                local dStr = (it.diffTag and it.diffTag ~= "") and ("|cff94a3b8[" .. it.diffTag .. "]|r ") or ""
                local ilStr = (it.ilvl and it.ilvl > 0) and (" |cff94a3b8[" .. it.ilvl .. "]|r") or ""
                local qCol = QUAL_COL[it.quality or 4] or "|cffffffff"
                r.name:SetText(dStr .. qCol .. (it.name or "?") .. "|r" .. ilStr)
                r.source:SetText(it.srcText and ("|cffc8bea8" .. it.srcText .. "|r") or "|cff78716cДобыча / сундуки инста|r")
                if it.cat == "done" then
                    r.status:SetText("|cff00ffffТитанич. 90%|r")
                    r.gain:SetText("|cff40ff40Готово|r")
                elseif it.cat == "forge" then
                    r.status:SetText(string.format("|cffffd200Ковка %d%% -> 90%%|r", it.curPct or 20))
                    r.gain:SetText((it.remainStats > 0) and ("|cffffd200+" .. FormatShortStat(it.remainStats) .. "|r") or "")
                else
                    r.status:SetText("|cff40ff40Новый (0%)|r")
                    r.gain:SetText((it.remainStats > 0) and ("|cff38bdf8+" .. FormatShortStat(it.remainStats) .. "|r") or "")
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

        if sel then
            local icPath = (type(AP.GetZoneIcon) == "function") and AP:GetZoneIcon(sel.zoneId, sel.isRaid, true) or "Interface\\Icons\\INV_Misc_Map_01"
            instFrame.selIcon:SetTexture(icPath)
            instFrame.selTitle:SetText("|cfffce08c" .. (sel.zoneName or "?") .. "|r")
            local done = (za and za.completedCount) or sel.completedCount or 0
            local tot = (za and za.totalPool) or sel.totalPool or 0
            local pct = (tot > 0) and math.floor((done / tot) * 100 + 0.5) or 0
            instFrame.selSub:SetText(string.format("Освоено |cff4ade80%d/%d (%d%%)|r  |cff475569-|r  Новых |cff4ade80%d|r  |cff475569-|r  Ковка |cfffbbf24%d|r  |cff475569-|r  Показано |cffffffff%d|r",
                done, tot, pct, (za and za.newCount) or sel.newCount or 0, (za and za.forgeCount) or sel.forgeCount or 0, #items))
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
        local lockedMap = AP:GetLockedZonesMap()
        local raw = {}
        local seenZ = {}
        local function AddZoneCandidate(zid)
            if not zid or seenZ[zid] then return end
            if type(AP.IsZoneInstance) == "function" and not AP:IsZoneInstance(zid) then return end
            seenZ[zid] = true
            local za = AP:GetZoneAnalysis(zid, { scope = "hero", excludeHeavyQuests = false })
            if za and (za.totalPool or 0) > 0 then
                za.isLocked = (lockedMap and lockedMap[zid]) and true or false
                table.insert(raw, za)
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
        local qNorm = (st.query ~= "") and AP.Norm(st.query) or nil
        local zones = {}
        for _, z in ipairs(raw) do
            local ok = true
            if qNorm then
                local zHit = AP.Norm(z.zoneName or ""):find(qNorm, 1, true) ~= nil
                if not zHit then
                    local m = FindZoneMatchingItems(z.zoneId, qNorm, 0, "hero")
                    if not (m and (m.count or 0) > 0) then ok = false end
                end
            end
            if ok then table.insert(zones, z) end
        end
        if qNorm and not st.preserveSel then
            for _, z in ipairs(zones) do
                if AP.Norm(z.zoneName or ""):find(qNorm, 1, true) then
                    st.selZoneId = z.zoneId
                    break
                end
            end
        end
        st.preserveSel = false
        local foundSel = false
        for _, z in ipairs(zones) do
            if z.zoneId == st.selZoneId then foundSel = true; break end
        end
        if not foundSel and zones[1] then
            st.selZoneId = zones[1].zoneId
            st.selZoneName = zones[1].zoneName
        end
        st.zones = zones
        for _, b in ipairs(instFrame.statusBtns or {}) do
            PS.PaintBtn(b, (b.id == st.status) and "gold" or "dark")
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
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        title:SetPoint("TOPLEFT", 42, -12)
        title:SetText("|cfffce08cВещи по инстам (AttuneParser)|r")
        PS.ApplyFont(title, "H", 15)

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

        local sWrap = CreateFrame("Frame", nil, f)
        sWrap:SetPoint("TOPLEFT", sx + 4, -52)
        sWrap:SetPoint("RIGHT", f, "RIGHT", -16, 0)
        sWrap:SetHeight(20)
        PS.StyleInput(sWrap)
        local sEdit = CreateFrame("EditBox", "AttuneParserInstanceSearchBox", sWrap)
        sEdit:SetAllPoints(sWrap)
        if sEdit.SetTextInsets then sEdit:SetTextInsets(8, 22, 0, 0) end
        PS.WireEditBox(sEdit, sWrap)
        PS.ApplyFont(sEdit, "R", 12)
        if sEdit.SetFrameLevel and sWrap.GetFrameLevel then sEdit:SetFrameLevel((sWrap:GetFrameLevel() or 1) + 2) end
        local sPh = sWrap:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        sPh:SetPoint("LEFT", sWrap, "LEFT", 8, 0)
        PS.ApplyFont(sPh, "R", 11.5)
        sPh:SetText("Поиск вещи или инста...")
        local sClr = PS.MakeBtn(sWrap, 18, 18, "x", "dark")
        sClr:SetPoint("RIGHT", sWrap, "RIGHT", -1, 0)
        if sClr.SetFrameLevel and sEdit.GetFrameLevel then sClr:SetFrameLevel((sEdit:GetFrameLevel() or 1) + 2) end
        sClr:Hide()
        sClr:SetScript("OnClick", function()
            f._suppressSearch = true
            sEdit:SetText("")
            f._suppressSearch = false
            st.query = ""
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
        leftBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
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
            local nm = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            PS.ApplyFont(nm, "B", 11.5)
            nm:SetPoint("TOPLEFT", ic, "TOPRIGHT", 5, 0)
            nm:SetPoint("RIGHT", r, "RIGHT", -38, 0)
            nm:SetJustifyH("LEFT")
            if nm.SetWordWrap then nm:SetWordWrap(false) end
            r.name = nm
            local pt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            PS.ApplyFont(pt, "B", 11)
            pt:SetPoint("TOPRIGHT", -4, -3)
            pt:SetJustifyH("RIGHT")
            r.pctTxt = pt
            local sub = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            PS.ApplyFont(sub, "R", 10.5)
            sub:SetPoint("BOTTOMLEFT", ic, "BOTTOMRIGHT", 5, 2)
            sub:SetPoint("RIGHT", r, "RIGHT", -4, 0)
            sub:SetJustifyH("LEFT")
            if sub.SetWordWrap then sub:SetWordWrap(false) end
            r.sub = sub
            r:SetScript("OnClick", function(self)
                if not self.zoneRec then return end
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
        banner:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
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
        f.selTitle = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        f.selTitle:SetPoint("TOPLEFT", f.selIcon, "TOPRIGHT", 8, -2)
        f.selTitle:SetPoint("RIGHT", banner, "RIGHT", -8, 0)
        f.selTitle:SetJustifyH("LEFT")
        PS.ApplyFont(f.selTitle, "H", 14)
        f.selSub = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        f.selSub:SetPoint("BOTTOMLEFT", f.selIcon, "BOTTOMRIGHT", 8, 2)
        f.selSub:SetPoint("RIGHT", banner, "RIGHT", -8, 0)
        f.selSub:SetJustifyH("LEFT")
        PS.ApplyFont(f.selSub, "R", 11.5)

        local rightBox = CreateFrame("Frame", nil, f)
        rightBox:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, -6)
        rightBox:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 38)
        rightBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        rightBox:SetBackdropColor(0.022, 0.026, 0.036, 0.24)
        rightBox:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)
        do
            local eb = CreateFrame("Frame", nil, rightBox)
            eb:SetSize(320, 74)
            eb:SetPoint("CENTER", rightBox, "CENTER", 0, 8)
            eb:Hide()
            local et = eb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            et:SetPoint("TOP", eb, "TOP", 0, -4)
            et:SetWidth(310)
            et:SetJustifyH("CENTER")
            PS.ApplyFont(et, "R", 11.5)
            et:SetText("|cff94a3b8В выбранном фильтре предметов нет.|r")
            local rb = PS.MakeBtn(eb, 146, 22, "Сбросить фильтры", "dark")
            rb:SetPoint("BOTTOM", eb, "BOTTOM", 0, 4)
            rb:SetScript("OnClick", function()
                st.status = "need"
                st.query = ""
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
            r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            PS.ApplyFont(r.name, "B", 11.5)
            r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, -1)
            r.name:SetPoint("RIGHT", r, "RIGHT", -122, 0)
            r.name:SetJustifyH("LEFT")
            if r.name.SetWordWrap then r.name:SetWordWrap(false) end
            r.source = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            PS.ApplyFont(r.source, "R", 10.5)
            r.source:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, 1)
            r.source:SetPoint("RIGHT", r, "RIGHT", -122, 0)
            r.source:SetJustifyH("LEFT")
            if r.source.SetWordWrap then r.source:SetWordWrap(false) end
            r.status = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            PS.ApplyFont(r.status, "B", 11)
            r.status:SetPoint("TOPRIGHT", -6, -3)
            r.status:SetJustifyH("RIGHT")
            r.gain = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            PS.ApplyFont(r.gain, "B", 11)
            r.gain:SetPoint("BOTTOMRIGHT", -6, 3)
            r.gain:SetJustifyH("RIGHT")
            r:SetScript("OnEnter", function(self)
                local it = self.itemData
                if not it then return end
                PS.AnchorSideTooltip(GameTooltip, self, f)
                AP:BuildItemTooltip(GameTooltip, it.id, {
                    sfx = it.sfx, link = it.link, name = it.name, quality = it.quality,
                    zoneId = it.zoneId, maxSources = 6,
                    hint = "|cff94a3b8ЛКМ: осмотр | Shift+ЛКМ: в чат | Ctrl+ЛКМ: примерить|r",
                })
                GameTooltip:Show()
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

        local foot = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(foot, "R", 11)
        foot:SetPoint("BOTTOMLEFT", 16, 14)
        foot:SetText("|cff64748bЛКМ: осмотр вещи  |  Shift+ЛКМ: в чат  |  Ctrl+ЛКМ: примерить|r")

        f:SetScript("OnShow", function(self) RaiseFrameFront(self) end)
        f:SetScript("OnHide", function()
            if sEdit.ClearFocus then sEdit:ClearFocus() end
        end)
        f:Hide()
        instFrame = f
        return f
    end

    function AP:OpenInstanceItems(zoneIdOrName, optsOrName, maybeOpts)
        local opts = (type(optsOrName) == "table") and optsOrName or maybeOpts or {}
        local hintName = (type(optsOrName) == "string") and optsOrName or opts.zoneName
        local zid, zName = nil, nil
        if type(zoneIdOrName) == "number" then
            zid = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneIdOrName]) or zoneIdOrName
            local zm = AP.Data and AP.Data.Zones and AP.Data.Zones[zid]
            zName = (zm and zm.name) or hintName
        elseif type(zoneIdOrName) == "string" and zoneIdOrName ~= "" then
            zid = AP:FindZoneByName(zoneIdOrName)
            local zm = zid and AP.Data and AP.Data.Zones and AP.Data.Zones[zid]
            zName = (zm and zm.name) or zoneIdOrName
        end

        if zid and zid > 0 and type(AP.IsZoneInstance) == "function" and not AP:IsZoneInstance(zid) then
            DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r " .. tostring(zName or zid) .. " - открытая локация (вещи по инстам недоступны).")
            return false
        end

        local ttpOpen = rawget(_G, "TalorianTP_OpenAnalysisForZone")
        if type(ttpOpen) == "function" then
            return ttpOpen(zid, zName, opts)
        end

        local f = CreateStandaloneInstanceFrame()
        st.selZoneId = zid
        st.selZoneName = zName
        st.diffId = (tonumber(opts.diffId) and tonumber(opts.diffId) > 0) and tonumber(opts.diffId) or nil
        st.preserveSel = (zid ~= nil)
        st.scrollToSel = true
        st.targetItemId = opts.itemId or nil
        st.hlItemId = opts.itemId or nil
        st.query = opts.query or ""
        if opts.status then
            st.status = opts.status
        elseif opts.itemId or (opts.query and opts.query ~= "") then
            st.status = "all"
        elseif zid then
            local za = AP:GetZoneAnalysis(zid, { scope = "hero", excludeHeavyQuests = false })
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

    local hdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    hdr:SetPoint("TOPLEFT", f, "TOPLEFT", 54, -10)
    hdr:SetText("|cffffd200AttuneParser|r  |cff64748bv" .. tostring(AP.VERSION) .. "|r")
    PS.ApplyFont(hdr, "H", 18)

    f.subText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.subText:SetPoint("TOPLEFT", f, "TOPLEFT", 54, -32)
    f.subText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -18, -32)
    f.subText:SetHeight(16)
    f.subText:SetJustifyH("LEFT")
    PS.ApplyFont(f.subText, "R", 11.5)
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
            AP:RequestServerSync(true)
            DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Запрошено обновление вех и прогресса с сервера.")
            AP.After(0.5, function() AP:RefreshUI() end, "ap_ui_claim_hdr")
            return
        end
        if (ms.claimable or 0) > 0 then
            local n = AP:ClaimAllMilestones()
            DEFAULT_CHAT_FRAME:AddMessage("|cff40ff40[AttuneParser]|r Отправлено запросов на награды вех: " .. n)
            AP.After(0.6, function() AP:RefreshUI() end, "ap_ui_claim_hdr")
        else
            AP:RequestServerSync(false)
            AP:OpenUI("summary")
            if not ms.loaded then
                DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Вехи загружаются с сервера... Открыт «Обзор и Дары».")
            else
                DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff38bdf8[AttuneParser]|r Вехи: поглощено %d | доступно наград: 0%s",
                    ms.done or 0, ms.nextNeed and (" | след. веха на " .. ms.nextNeed .. " (ост. " .. (ms.nextRemain or 0) .. ")") or ""))
            end
        end
    end)
    f.claimBtn:SetScript("OnEnter", function(self)
        local ms = AP:GetMilestonesSummary()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("|cffffd200Вехи поглощения|r")
        if not ms.loaded then
            GameTooltip:AddLine("Данные вех еще не загружены с сервера.", 0.9, 0.9, 0.9)
        else
            GameTooltip:AddLine(string.format("Поглощено: |cffffffff%d|r | Доступно наград: %s%d|r",
                ms.done or 0, (ms.claimable or 0) > 0 and "|cff40ff40" or "|cff94a3b8", ms.claimable or 0), 1, 1, 1)
            local list = (AP.serverMilestones and AP.serverMilestones.list) or {}
            local shown = 0
            for _, m in ipairs(list) do
                if m.state == 1 or (m.state == 0 and (m.need or 0) > (ms.done or 0)) then
                    local rew = {}
                    if (m.elixir or 0) > 0 then table.insert(rew, m.elixir .. " эликс.") end
                    if (m.epic or 0) > 0 then table.insert(rew, m.epic .. " эпик") end
                    if (m.leg or 0) > 0 then table.insert(rew, m.leg .. " лег") end
                    if (m.tit or 0) > 0 then table.insert(rew, m.tit .. " титан") end
                    local rStr = #rew > 0 and table.concat(rew, ", ") or "награда"
                    if m.state == 1 then
                        GameTooltip:AddLine(string.format("  |cff40ff40[Готово]|r %d предм. -> %s", m.need or 0, rStr), 1, 1, 1)
                    else
                        GameTooltip:AddLine(string.format("  |cffffd200[%d]|r ост. %d -> %s", m.need or 0, math.max(0, (m.need or 0) - (ms.done or 0)), rStr), 0.85, 0.85, 0.85)
                    end
                    shown = shown + 1
                    if shown >= 4 then break end
                end
            end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff94a3b8ЛКМ: забрать доступные вехи / открыть «Обзор и Дары»\nПКМ: обновить данные с сервера|r", 1, 1, 1)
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
        { key = "server", label = "События и Боссы", w = 120, blockKey = "blkTabServer", tip = "Настройки автопоглощения, автопродажи, Банка вещей и таймеры мировых боссов." },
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

    f.tabPanels.top = BuildTopTab(content)
    f.tabPanels.summary = BuildSummaryTab(content)
    f.tabPanels.bags = BuildBagsTab(content)
    f.tabPanels.sets = BuildSetsTab(content)
    f.tabPanels.settings = BuildSettingsTab(content)
    f.tabPanels.server = (type(AP.BuildServerSyncTab) == "function") and AP.BuildServerSyncTab(content) or CreateFrame("Frame", nil, content)

    f.activeTab = "top"
    f:SetScript("OnShow", function()
        PlaySound("igCharacterInfoOpen")
        AP:RefreshUI()
    end)
    f:SetScript("OnHide", function()
        local eb = rawget(_G, "AttuneParserGithubLinkEditBox")
        if eb and eb.ClearFocus then eb:ClearFocus() end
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
    end
    for k, panel in pairs(mainFrame.tabPanels) do
        if k == mainFrame.activeTab then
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

        local wTitle = wf:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        PS.ApplyFont(wTitle, "H", 15)
        wTitle:SetPoint("TOPLEFT", 50, -11)
        wTitle:SetText("|cffffd200Настройка интерфейса AttuneParser v" .. tostring(AP.VERSION) .. "|r")

        local wSub = wf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(wSub, "R", 11.5)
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

        local preLbl = wf:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        PS.ApplyFont(preLbl, "B", 11.5)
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

            local mk = chk:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            PS.ApplyFont(mk, "B", 11.5)
            mk:SetPoint("CENTER", 0, 0)
            r.mk = mk

            local ttl = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            PS.ApplyFont(ttl, "B", 12)
            ttl:SetPoint("TOPLEFT", chk, "TOPRIGHT", 8, 1)
            ttl:SetPoint("RIGHT", r, "RIGHT", -8, 0)
            ttl:SetJustifyH("LEFT")
            r.ttl = ttl

            local dsc = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            PS.ApplyFont(dsc, "R", 11)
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

        local footNote = wf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        PS.ApplyFont(footNote, "R", 11)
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
    local f = CreateMainWindow()
    if tabKey and f.tabPanels[tabKey] then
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
        if tabKey and mainFrame.activeTab ~= tabKey and mainFrame.tabPanels[tabKey] then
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
        local cnt = (ms and ms.claimable) or 0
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

        b.badge = badgeWrap:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        PS.ApplyFont(b.badge, "B", 10)
        b.badge:SetPoint("CENTER", badgeWrap, "CENTER", 0, 0)
        b.badge:Hide()

        b:SetScript("OnDragStart", function(self)
            isDragging = true
            self:SetScript("OnUpdate", function()
                local mx, my = GetCursorPosition()
                local scale = Minimap:GetEffectiveScale()
                mx, my = mx / scale, my / scale
                local cx, cy = Minimap:GetCenter()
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
                GameTooltip:AddLine("Ждут награды за вехи: |cff40ff40+" .. ms.claimable .. "|r (кнопка «Вехи» внутри)", 1, 1, 1)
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
                if ms and (ms.claimable or 0) > 0 then
                    total = total + ms.claimable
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
                    AP.After(0.05, function() AP:RefreshUI() end, "ap_ui_debounced_refresh")
                end
                if AP._RefreshOnboardingWizard then AP._RefreshOnboardingWizard() end
                return
            end
        end
        UpdateMinimapBadge()
        if ev == "MILESTONES_UPDATED" or ev == "ATTUNE_UPDATED" or ev == "SERVER_SYNC_UPDATED" then
            AP.After(0.25, RefreshPrimeHubLive, "ap_ph_refresh")
        end
        if AP._RefreshOnboardingWizard then AP._RefreshOnboardingWizard() end
        if mainFrame and mainFrame:IsShown() then
            AP.After(0.08, function() AP:RefreshUI() end, "ap_ui_debounced_refresh")
        end
        if AP._RefreshStandaloneInstance and (ev == "ATTUNE_UPDATED" or ev == "ZONE_UPDATED" or ev == "FORGE_UPDATED" or ev == "ITEM_SOURCES_UPDATED") then
            AP.After(0.12, AP._RefreshStandaloneInstance, "ap_inst_live_ref")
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
    AP:RegisterCallback("TALORIAN_BRIDGE_UPDATED", OnLiveEvent)
    AP:RegisterCallback("SETTINGS_UPDATED", OnLiveEvent)
    AP:RegisterCallback("SERVER_SYNC_UPDATED", OnLiveEvent)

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
-- 5. P2P проверка версий (AP_VER), окно предложения обновить и копируемая ссылка
---------------------------------------------------------------------------
do
    local VER_PREFIX = "AP_VER"
    local ADDON_TITLE = "AttuneParser"
    local CHANNEL_COOLDOWN = 45
    local REPLY_COOLDOWN = 10

    local remoteBestVer = nil
    local remoteBestSender = nil
    local promptedDay = nil
    local pendingPrompt = false
    local lastSentAt = {}
    local lastReplyAt = {}
    local promptFrame, linkFrame

    local function ParseVersion(v)
        if type(v) ~= "string" then return nil end
        local maj, min, pat = v:match("^%s*[vV]?(%d+)%.(%d+)%.?(%d*)%s*$")
        maj = tonumber(maj)
        min = tonumber(min)
        pat = tonumber(pat) or 0
        if not maj or not min or maj > 99 or min > 999 or pat > 9999 then return nil end
        return maj, min, pat
    end

    function AP:CompareVersions(a, b)
        local a1, a2, a3 = ParseVersion(a)
        local b1, b2, b3 = ParseVersion(b)
        if not a1 or not b1 then return 0 end
        if a1 ~= b1 then return (a1 > b1) and 1 or -1 end
        if a2 ~= b2 then return (a2 > b2) and 1 or -1 end
        if a3 ~= b3 then return (a3 > b3) and 1 or -1 end
        return 0
    end

    function AP:GetUpdateTodayKey()
        if type(AP._GetTodayKey) == "function" then
            return tostring(AP._GetTodayKey())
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

    local function EnsureUpdateDB()
        AttuneParserDB = AttuneParserDB or {}
        return AttuneParserDB
    end

    function AP:GetAvailableUpdateVersion()
        if remoteBestVer and AP:CompareVersions(remoteBestVer, AP.VERSION) > 0 then
            return remoteBestVer, remoteBestSender
        end
        return nil, nil
    end

    function AP:IsUpdateDismissedToday()
        local db = EnsureUpdateDB()
        return db.updateDismissDay == AP:GetUpdateTodayKey()
    end

    function AP:ShowGithubLinkDialog(remoteVer)
        local url = tostring(AP.GITHUB_URL or "https://github.com/Soodoqie/AttuneParser")
        if not linkFrame then
            local f = CreateFrame("Frame", "AttuneParserLinkDialogFrame", UIParent)
            f:SetSize(436, 162)
            f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
            f:SetFrameStrata("DIALOG")
            f:SetToplevel(true)
            f:EnableMouse(true)
            f:SetMovable(true)
            f:RegisterForDrag("LeftButton")
            f:SetScript("OnDragStart", f.StartMoving)
            f:SetScript("OnDragStop", f.StopMovingOrSizing)
            f:SetClampedToScreen(true)
            PS.ApplyWindow(f, 38)
            table.insert(UISpecialFrames, "AttuneParserLinkDialogFrame")

            local cl = CreateFrame("Button", nil, f)
            cl:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -9)
            PS.StyleClose(cl, 22)
            cl:SetScript("OnClick", function() f:Hide() end)

            if PS.MakeMedallion then
                local emb = PS.MakeMedallion(f, 24, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", false)
                emb:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -9)
            end

            local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            PS.ApplyFont(title, "H", 14)
            title:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 42 or 14, -13)
            title:SetText("|cffffd200Ссылка на " .. ADDON_TITLE .. " (GitHub)|r")

            f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            PS.ApplyFont(f.sub, "R", 11.5)
            f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -52)
            f.sub:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -52)
            f.sub:SetJustifyH("LEFT")

            local eb = CreateFrame("EditBox", "AttuneParserLinkDialogEditBox", f)
            eb:SetSize(404, 26)
            eb:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -84)
            PS.StyleInput(eb)
            PS.WireEditBox(eb)
            PS.ApplyFont(eb, "B", 12)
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
                if self:GetText() ~= url then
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

        local rVer = remoteVer or AP:GetAvailableUpdateVersion()
        if rVer then
            linkFrame.sub:SetText(string.format(
                "Доступна версия |cff4ade80v%s|r (у вас v%s). Нажмите |cffffd200Ctrl+C|r, чтобы скопировать ссылку:",
                tostring(rVer), tostring(AP.VERSION)
            ))
        else
            linkFrame.sub:SetText("Нажмите |cffffd200Ctrl+C|r, чтобы скопировать ссылку на страницу аддона на GitHub:")
        end
        linkFrame.editBox:SetText(url)
        linkFrame:Show()
        RaiseFrameFront(linkFrame)
        if linkFrame.editBox.SetFocus then linkFrame.editBox:SetFocus() end
        if linkFrame.editBox.HighlightText then linkFrame.editBox:HighlightText() end
        return linkFrame
    end

    function AP:ShowUpdatePrompt(remoteVer, force)
        local rVer = remoteVer or AP:GetAvailableUpdateVersion()
        if not rVer or AP:CompareVersions(rVer, AP.VERSION) <= 0 then return nil end
        local today = AP:GetUpdateTodayKey()
        if not force then
            if promptedDay == today or AP:IsUpdateDismissedToday() then return nil end
            if InCombatLockdown and InCombatLockdown() then
                pendingPrompt = true
                return nil
            end
        end
        promptedDay = today
        pendingPrompt = false

        if not promptFrame then
            local f = CreateFrame("Frame", "AttuneParserUpdatePromptFrame", UIParent)
            f:SetSize(408, 184)
            f:SetPoint("CENTER", UIParent, "CENTER", 0, 70)
            f:SetFrameStrata("DIALOG")
            f:SetToplevel(true)
            f:EnableMouse(true)
            f:SetMovable(true)
            f:RegisterForDrag("LeftButton")
            f:SetScript("OnDragStart", f.StartMoving)
            f:SetScript("OnDragStop", f.StopMovingOrSizing)
            f:SetClampedToScreen(true)
            PS.ApplyWindow(f, 38)
            table.insert(UISpecialFrames, "AttuneParserUpdatePromptFrame")

            local cl = CreateFrame("Button", nil, f)
            cl:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -9)
            PS.StyleClose(cl, 22)
            cl:SetScript("OnClick", function() f:Hide() end)

            if PS.MakeMedallion then
                local emb = PS.MakeMedallion(f, 24, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", false)
                emb:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -9)
            end

            local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            PS.ApplyFont(title, "H", 14)
            title:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 42 or 14, -13)
            title:SetText("|cffffd200Доступно обновление " .. ADDON_TITLE .. "|r")

            f.body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            PS.ApplyFont(f.body, "R", 12)
            if f.body.SetSpacing then f.body:SetSpacing(3) end
            f.body:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -54)
            f.body:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -54)
            f.body:SetJustifyH("LEFT")

            local yesBtn = PS.MakeBtn(f, 168, 26, "Да - открыть ссылку", "green")
            yesBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 16)
            yesBtn:SetScript("OnClick", function()
                local v = f._remoteVer
                f:Hide()
                AP:ShowGithubLinkDialog(v)
            end)
            f.yesBtn = yesBtn

            local noBtn = PS.MakeBtn(f, 168, 26, "Нет - не сегодня", "dark")
            noBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 16)
            noBtn:SetScript("OnClick", function()
                local db = EnsureUpdateDB()
                db.updateDismissDay = AP:GetUpdateTodayKey()
                f:Hide()
            end)
            f.noBtn = noBtn

            promptFrame = f
        end

        promptFrame._remoteVer = rVer
        promptFrame.body:SetText(string.format(
            "Обнаружена более новая версия аддона %s!\nТекущая: |cff94a3b8v%s|r   ->   Новая: |cff4ade80v%s|r\n\nОткрыть окно с копируемой ссылкой на GitHub?",
            ADDON_TITLE, tostring(AP.VERSION), tostring(rVer)
        ))
        promptFrame:Show()
        RaiseFrameFront(promptFrame)
        return promptFrame
    end

    local function SendVerOnChannel(ch, kind, force)
        if type(SendAddonMessage) ~= "function" then return false end
        local now = GetTime()
        if not force and lastSentAt[ch] and (now - lastSentAt[ch]) < CHANNEL_COOLDOWN then
            return false
        end
        lastSentAt[ch] = now
        return pcall(SendAddonMessage, VER_PREFIX, kind .. ":" .. tostring(AP.VERSION), ch)
    end

    function AP:CheckForUpdates(forceBroadcast)
        local kind = "Q"
        if type(IsInGuild) == "function" and IsInGuild() then
            SendVerOnChannel("GUILD", kind, forceBroadcast)
        end
        local inBG = (type(UnitInBattleground) == "function" and UnitInBattleground("player") ~= nil)
        local nRaid = (type(GetNumRaidMembers) == "function" and GetNumRaidMembers()) or 0
        local nParty = (type(GetNumPartyMembers) == "function" and GetNumPartyMembers()) or 0
        if inBG then
            SendVerOnChannel("BATTLEGROUND", kind, forceBroadcast)
        elseif nRaid > 0 then
            SendVerOnChannel("RAID", kind, forceBroadcast)
        elseif nParty > 0 then
            SendVerOnChannel("PARTY", kind, forceBroadcast)
        end
    end

    local function OnVersionAddonMessage(prefix, msg, dist, sender)
        if prefix ~= VER_PREFIX or type(msg) ~= "string" then return end
        local me = type(UnitName) == "function" and UnitName("player") or nil
        if me and sender then
            local baseSender = tostring(sender):match("^([^%-]+)") or tostring(sender)
            if baseSender == me then return end
        end
        local kind, ver = msg:match("^([VQ]):([%d%.]+)$")
        if not kind or not ver then return end
        local cmp = AP:CompareVersions(ver, AP.VERSION)
        if cmp > 0 then
            if not remoteBestVer or AP:CompareVersions(ver, remoteBestVer) > 0 then
                remoteBestVer = ver
                remoteBestSender = sender
                local db = EnsureUpdateDB()
                db.lastSeenRemoteVer = ver
            end
            if mainFrame and mainFrame:IsShown() then
                AP.After(0.05, function() AP:RefreshUI() end, "ap_ver_ui_ref")
            end
            if promptedDay ~= AP:GetUpdateTodayKey() and not AP:IsUpdateDismissedToday() then
                if InCombatLockdown and InCombatLockdown() then
                    pendingPrompt = true
                else
                    AP:ShowUpdatePrompt(remoteBestVer, false)
                end
            end
        elseif kind == "V" and cmp >= 0 and dist and dist ~= "" and dist ~= "WHISPER" then
            -- Another peer already broadcast an up-to-date version on this channel: suppress reply storm
            lastReplyAt[dist] = GetTime()
        elseif kind == "Q" and cmp < 0 and dist and dist ~= "" and dist ~= "WHISPER" then
            local now = GetTime()
            if not lastReplyAt[dist] or (now - lastReplyAt[dist]) >= REPLY_COOLDOWN then
                lastReplyAt[dist] = now
                if type(SendAddonMessage) == "function" then
                    pcall(SendAddonMessage, VER_PREFIX, "V:" .. tostring(AP.VERSION), dist)
                end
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
            if db.lastSeenRemoteVer and AP:CompareVersions(db.lastSeenRemoteVer, AP.VERSION) > 0 then
                remoteBestVer = db.lastSeenRemoteVer
            end
        elseif event == "CHAT_MSG_ADDON" then
            OnVersionAddonMessage(a1, a2, a3, a4)
        elseif event == "PLAYER_ENTERING_WORLD" then
            AP.After(4.0, function() AP:CheckForUpdates(false) end, "ap_ver_enter")
        elseif event == "PARTY_MEMBERS_CHANGED" or event == "RAID_ROSTER_UPDATE" then
            AP.After(2.0, function() AP:CheckForUpdates(false) end, "ap_ver_group")
        elseif event == "PLAYER_REGEN_ENABLED" then
            if pendingPrompt and remoteBestVer and promptedDay ~= AP:GetUpdateTodayKey() and not AP:IsUpdateDismissedToday() then
                AP:ShowUpdatePrompt(remoteBestVer, false)
            end
        end
    end)
end
