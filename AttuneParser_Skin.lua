-- AttuneParser_Skin.lua - Фирменный скин WoW Prime (AtlasTexture.blp + бронзовый fallback)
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
    local BD_SOLID_1 = { bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 }
    local BD_INSET_1 = { bgFile = WHITE, edgeFile = WHITE, edgeSize = 1, insets = { left = 1, right = 1, top = 1, bottom = 1 } }
    local BD_EDGE_1  = { edgeFile = WHITE, edgeSize = 1 }
    local BD_FILL    = { bgFile = WHITE }
    PS.WHITE = WHITE
    PS.BD_SOLID_1 = BD_SOLID_1
    PS.BD_INSET_1 = BD_INSET_1
    PS.BD_EDGE_1  = BD_EDGE_1
    PS.BD_FILL    = BD_FILL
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

    function PS.MakeText(parent, role, sz, template, layer)
        local fs = parent:CreateFontString(nil, layer or "OVERLAY", template or "GameFontHighlightSmall")
        if role then PS.ApplyFont(fs, role, sz) end
        return fs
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
                rim:SetBackdrop(BD_EDGE_1)
                rim:SetBackdropBorderColor(0.66, 0.52, 0.24, 0.78)
                local inRim = CreateFrame("Frame", nil, rim)
                inRim:SetPoint("TOPLEFT", rim, "TOPLEFT", 4, -4)
                inRim:SetPoint("BOTTOMRIGHT", rim, "BOTTOMRIGHT", -4, 4)
                inRim:SetBackdrop(BD_EDGE_1)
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
            f:SetBackdrop(BD_INSET_1)
            f:SetBackdropColor(0.07, 0.07, 0.09, 0.96)
            f:SetBackdropBorderColor(0.60, 0.48, 0.26, 0.85)
        end
    end
    function PS.StyleBox(f, aBg, goldBorder)
        if not f then return end
        local alphaBg = aBg or 0.56
        f:SetBackdrop(BD_SOLID_1)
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
            if btn._psFallbackTxt then btn._psFallbackTxt:Hide() end
            for _, rg in ipairs({ btn:GetRegions() }) do
                if rg.GetObjectType and rg:GetObjectType() == "FontString" then rg:Hide() end
            end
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
            btn:SetBackdrop(BD_SOLID_1)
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
            b:SetBackdrop(BD_SOLID_1)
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
            gr:SetBackdrop(BD_EDGE_1)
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
    function PS.StyleCardRow(r)
        if not r then return end
        local h = (r.GetHeight and r:GetHeight()) or 36
        if not r._psFlatBg then
            local fb = r:CreateTexture(nil, "BACKGROUND")
            fb:SetPoint("TOPLEFT", 1, -1)
            fb:SetPoint("BOTTOMRIGHT", -1, 1)
            fb:SetTexture(WHITE)
            fb:SetVertexColor(0.045, 0.052, 0.072, 0.68)
            r._psFlatBg = fb
        end
        if PS.CheckPbgTex("row") then
            r:SetBackdrop(nil)
            r._psRowBg = PS.MakeSlice3(r, PBG_TEX_DIR .. "row", "BACKGROUND", h, 0.25)
            r._psRowSel = PS.MakeSlice3(r, PBG_TEX_DIR .. (PS.CheckPbgTex("row_sel") and "row_sel" or "row"), "BORDER", h, 0.25)
            r._psRowSel:SetVertexColor(0.85, 0.70, 0.36, 0.68)
            r._psRowSel:Hide()
            r._psRowHov = PS.MakeSlice3(r, PBG_TEX_DIR .. (PS.CheckPbgTex("row_hover") and "row_hover" or "row"), "HIGHLIGHT", h, 0.25)
            r._psRowHov:SetVertexColor(0.95, 0.78, 0.36)
            r._psRowHov:SetAlpha(0.32)
        elseif PS.CheckPrimeTex("btn_dark") then
            r:SetBackdrop(nil)
            r._psRowBg = PS.MakeSlice3(r, PRIME_TEX_DIR .. "btn_dark", "BACKGROUND", h, 0.25)
            r._psRowBg:SetAlpha(0.28)
            r._psRowHov = PS.MakeSlice3(r, PRIME_TEX_DIR .. PS.PrimeTex("btn_dark_hover", "btn_dark"):gsub(".*\\([^\\]+)$", "%1"), "HIGHLIGHT", h, 0.25)
            r._psRowHov:SetAlpha(0.34)
        end
    end
    function PS.PaintCardRow(r, isSelected, hasLock)
        if not r then return end
        if r._psFlatBg then
            if isSelected then
                r._psFlatBg:SetVertexColor(0.16, 0.13, 0.06, 0.86)
            elseif hasLock then
                r._psFlatBg:SetVertexColor(0.05, 0.15, 0.08, 0.76)
            else
                r._psFlatBg:SetVertexColor(0.045, 0.052, 0.072, 0.64)
            end
        end
        if r._psRowBg then
            if isSelected then
                if r._psRowSel then r._psRowSel:Show() end
                r._psRowBg:SetVertexColor(0.92, 0.78, 0.44, 0.48)
                if r.selBar then r.selBar:Show() end
                if r.title then r.title:SetTextColor(1, 0.93, 0.72, 1) end
            elseif hasLock then
                if r._psRowSel then r._psRowSel:Hide() end
                r._psRowBg:SetVertexColor(0.34, 0.78, 0.44, 0.36)
                if r.selBar then r.selBar:Hide() end
                if r.title then r.title:SetTextColor(0.86, 0.98, 0.88, 1) end
            else
                if r._psRowSel then r._psRowSel:Hide() end
                r._psRowBg:SetVertexColor(0.30, 0.34, 0.42, 0.20)
                if r.selBar then r.selBar:Hide() end
                if r.title then r.title:SetTextColor(0.94, 0.90, 0.82, 1) end
            end
            return
        end
        if isSelected then
            r:SetBackdropColor(0.24, 0.19, 0.09, 0.94)
            r:SetBackdropBorderColor(0.92, 0.76, 0.32, 0.90)
            if r.selBar then r.selBar:Show() end
            if r.title then r.title:SetTextColor(1, 0.93, 0.72, 1) end
        elseif hasLock then
            r:SetBackdropColor(0.08, 0.20, 0.11, 0.84)
            r:SetBackdropBorderColor(0.24, 0.68, 0.34, 0.75)
            if r.selBar then r.selBar:Hide() end
            if r.title then r.title:SetTextColor(0.86, 0.98, 0.88, 1) end
        else
            r:SetBackdropColor(0.065, 0.072, 0.095, 0.74)
            r:SetBackdropBorderColor(0.42, 0.38, 0.30, 0.34)
            if r.selBar then r.selBar:Hide() end
            if r.title then r.title:SetTextColor(0.94, 0.90, 0.82, 1) end
        end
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
            r:SetBackdrop(BD_FILL)
            r:SetBackdropColor(0.05, 0.055, 0.07, isOdd and 0.48 or 0.28)
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(r)
            hl:SetTexture(0.92, 0.74, 0.28, 0.13)
            r:SetHighlightTexture(hl)
        else
            r:SetBackdrop(BD_SOLID_1)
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
        wrap:SetBackdrop(BD_SOLID_1)
        wrap:SetBackdropColor(0.025, 0.030, 0.042, 0.78)
        wrap:SetBackdropBorderColor(0.42, 0.46, 0.56, 0.20)
        if PS.CheckPbgTex("row") and not wrap._psInBg then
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
            fr:SetBackdrop(BD_EDGE_1)
            fr:SetBackdropBorderColor(0.94, 0.78, 0.34, 0.72)
            fr:Hide()
            targetWrap._psFocusRing = fr
        end
        if eb.HookScript and not eb._psFocusHooked then
            eb._psFocusHooked = true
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
    function PS.AttachScroll(parent, listHeight, rowH, visCount, onUpdateFn, globalName)
        local sf = CreateFrame("Frame", globalName, parent)
        sf.offset = 0
        sf._offset = 0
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
            sf._offset = newOff
            layoutThumb()
            if onUpdateFn then onUpdateFn(sf.offset) end
        end

        -- Arrows need repeat ticks only during a press and a short grace
        -- period for OnClick. Idle scroll bars have no frame callback.
        local updateInput
        local function trackInput()
            bar:SetScript("OnUpdate", updateInput)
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
                trackInput()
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
            if not cy then return end
            dragStartY = cy
            dragStartOff = sf.offset or 0
            isDragging = true
            trackInput()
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
                trackInput()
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
            bar:SetScript("OnUpdate", nil)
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
        updateInput = function(_, elapsed)
            if not isDragging and not up._held and not dn._held and not up._mouseStepped and not dn._mouseStepped then
                bar:SetScript("OnUpdate", nil)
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
        end

        local function onWheel(_, delta)
            if not delta or delta == 0 then return end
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
        function sf:SyncCount(totalCount)
            if self._inSync then return end
            self._inSync = true
            self._skipRender = true
            self:SetTotal(totalCount or 0, true)
            self._skipRender = false
            self._inSync = false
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

    function PS.ApplyCleanCrop(tex, path)
        if not tex or not tex.SetTexCoord then return end
        if type(path) == "string" and path:find("PrimeHub\\tex\\", 1, true) then
            tex:SetTexCoord(0, 1, 0, 1)
        else
            tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
    end
    local ApplyCleanTexCoord = PS.ApplyCleanCrop
    function PS.AttachBtnIcon(btn, primeRel, fallbackIcon, iconSz)
        if not btn then return nil end
        local sz = iconSz or 14
        local texPath = PS.PrimeTex(primeRel, fallbackIcon)
        if not texPath then return nil end
        local lbl = btn.txt or btn.label
        local ic = btn._psIcon
        if not ic then
            ic = btn:CreateTexture(nil, "ARTWORK")
            ic:SetSize(sz, sz)
            ic:SetPoint("LEFT", btn, "LEFT", 6, 0)
            btn._psIcon = ic
            if lbl then
                lbl:ClearAllPoints()
                lbl:SetPoint("LEFT", ic, "RIGHT", 4, 0)
                lbl:SetPoint("RIGHT", btn, "RIGHT", -5, 0)
                lbl:SetJustifyH("CENTER")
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
            chk:SetBackdrop(BD_SOLID_1)
            chk:SetBackdropColor(0.06, 0.20, 0.11, 0.85)
            chk:SetBackdropBorderColor(0.28, 0.80, 0.44, 0.60)
            if chk._primeChkTex then
                chk._primeChkTex:Show()
                if mark then mark:SetText("") end
            elseif mark then
                mark:SetText("|cff4ade80V|r")
            end
        else
            chk:SetBackdrop(BD_SOLID_1)
            chk:SetBackdropColor(0.03, 0.035, 0.048, 0.72)
            chk:SetBackdropBorderColor(0.45, 0.48, 0.58, 0.20)
            if chk._primeChkTex then chk._primeChkTex:Hide() end
            if mark then mark:SetText("") end
        end
    end
end
