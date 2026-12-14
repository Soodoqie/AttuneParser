# -*- coding: utf-8 -*-
"""Static and Lua 5.1 safety checks for AttuneParser (and optional sibling TalorianTP)."""

import argparse
import base64
import hashlib
import json
import os
import re
import struct
import sys
import time

AP_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
    "if", "in", "local", "nil", "not", "or", "repeat", "return", "then", "true",
    "until", "while",
}


def find_talorian_dir(cli_dir):
    if cli_dir:
        return cli_dir if os.path.isdir(cli_dir) else None
    env_dir = os.environ.get("TALORIAN_TP_DIR")
    if env_dir and os.path.isdir(env_dir):
        return env_dir
    sibling = os.path.join(os.path.dirname(AP_ROOT), "TalorianTP")
    if os.path.isfile(os.path.join(sibling, "TalorianTP.lua")):
        return sibling
    return None


def check_delimiters(txt, label):
    stack = []
    pairs = {"(": ")", "[": "]", "{": "}"}
    close_map = {v: k for k, v in pairs.items()}
    i, n = 0, len(txt)
    line_no = 1
    while i < n:
        ch = txt[i]
        if ch == "\n":
            line_no += 1
            i += 1
            continue
        if txt.startswith("--", i):
            m = re.match(r"--\[(=*)\[", txt[i : i + 24])
            if m:
                end_tag = "]" + m.group(1) + "]"
                idx = txt.find(end_tag, i + len(m.group(0)))
                if idx == -1:
                    raise AssertionError(f"Unclosed long comment in {label}:{line_no}")
                line_no += txt[i : idx + len(end_tag)].count("\n")
                i = idx + len(end_tag)
                continue
            idx = txt.find("\n", i)
            i = n if idx == -1 else idx
            continue
        if ch in ('"', "'"):
            q = ch
            i += 1
            while i < n:
                c2 = txt[i]
                if c2 == "\\":
                    i += 2
                    continue
                if c2 == "\n":
                    line_no += 1
                if c2 == q:
                    i += 1
                    break
                i += 1
            continue
        if ch == "[":
            m = re.match(r"\[(=*)\[", txt[i : i + 24])
            if m:
                end_tag = "]" + m.group(1) + "]"
                idx = txt.find(end_tag, i + len(m.group(0)))
                if idx == -1:
                    raise AssertionError(f"Unclosed long string in {label}:{line_no}")
                line_no += txt[i : idx + len(end_tag)].count("\n")
                i = idx + len(end_tag)
                continue
        if ch in pairs:
            stack.append((ch, line_no))
        elif ch in close_map:
            if not stack or stack[-1][0] != close_map[ch]:
                raise AssertionError(f"Delimiter mismatch {ch} at {label}:{line_no} (stack={stack[-3:]})")
            stack.pop()
        i += 1
    if stack:
        raise AssertionError(f"Unclosed delimiters in {label}: {stack[:5]}")


def check_string_format(txt, label):
    for m in re.finditer(r'tonumber\(\s*select\(\s*1\s*,', txt):
        ln = txt.count("\n", 0, m.start()) + 1
        raise AssertionError(f"Lua 5.1 multi-return trap tonumber(select(1, ...)) at {label}:{ln} (use tonumber((fn())) or local v = fn())")
    fmt_cnt = 0
    for m in re.finditer(r'string\.format\("([^"\n]+)"', txt):
        fmt_cnt += 1
        fmt = m.group(1)
        cleaned = re.sub(r"%(?:%|[-+ #0]*\d*(?:\.\d+)?[cdiouxXeEfgGsq])", "", fmt)
        if "%" in cleaned:
            ln = txt.count("\n", 0, m.start()) + 1
            raise AssertionError(f"Stray % in string.format at {label}:{ln}: {fmt}")
    return fmt_cnt


def lua51_top_locals(path):
    text = open(path, encoding="utf-8").read()
    i, n = 0, len(text)
    line = 1
    tokens = []
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif c in " \t\r\f\v":
            i += 1
        elif c == "-" and text[i : i + 2] == "--":
            m = re.match(r"--\[(=*)\[", text[i : i + 24])
            if m:
                close = "]" + m.group(1) + "]"
                j = text.find(close, i + len(m.group(0)))
                if j == -1:
                    line += text[i:].count("\n")
                    break
                line += text[i : j + len(close)].count("\n")
                i = j + len(close)
            else:
                j = text.find("\n", i)
                i = j if j != -1 else n
        elif c == "[" and re.match(r"\[(=*)\[", text[i : i + 24]):
            m = re.match(r"\[(=*)\[", text[i : i + 24])
            close = "]" + m.group(1) + "]"
            j = text.find(close, i + len(m.group(0)))
            if j == -1:
                tokens.append(("STR", "", line))
                break
            line += text[i : j + len(close)].count("\n")
            tokens.append(("STR", "", line))
            i = j + len(close)
        elif c in ('"', "'"):
            q = c
            i += 1
            while i < n:
                if text[i] == "\\":
                    if text[i : i + 2] == "\\\n":
                        line += 1
                    i += 2
                elif text[i] == q:
                    i += 1
                    break
                else:
                    if text[i] == "\n":
                        line += 1
                    i += 1
            tokens.append(("STR", "", line))
        elif c.isalpha() or c == "_":
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] == "_"):
                j += 1
            w = text[i:j]
            tokens.append(("KW" if w in KEYWORDS else "ID", w, line))
            i = j
        elif c.isdigit() or (c == "." and i + 1 < n and text[i + 1].isdigit()):
            m = re.match(r"0[xX][0-9a-fA-F]+|\d*\.?\d+(?:[eE][+-]?\d+)?", text[i:])
            tokens.append(("NUM", m.group(0), line))
            i += len(m.group(0))
        elif text[i : i + 3] == "...":
            tokens.append(("SYM", "...", line))
            i += 3
        elif text[i : i + 2] in ("==", "~=", "<=", ">=", ".."):
            tokens.append(("SYM", text[i : i + 2], line))
            i += 2
        else:
            tokens.append(("SYM", c, line))
            i += 1

    frames = [{"name": "<file>", "line": 1, "blocks": [0], "peak": 0, "peak_line": 1, "struct": []}]
    all_peaks = []
    idx = 0
    nt = len(tokens)
    while idx < nt:
        typ, val, ln = tokens[idx]
        cf = frames[-1]
        if typ == "KW" and val == "function":
            j = idx + 1
            while j < nt and tokens[j][1] != "(":
                j += 1
            nm = "".join(tokens[k][1] for k in range(idx + 1, j)) or f"<anon@{ln}>"
            k = j + 1
            pc = 0
            while k < nt and tokens[k][1] != ")":
                if tokens[k][0] == "ID":
                    pc += 1
                k += 1
            if ":" in nm:
                pc += 1
            frames.append({"name": nm, "line": ln, "blocks": [pc], "peak": pc, "peak_line": ln, "struct": []})
            idx = k + 1
            continue
        if typ == "KW" and val == "local":
            if idx + 1 < nt and tokens[idx + 1][0] == "KW" and tokens[idx + 1][1] == "function":
                cf["blocks"][-1] += 1
                if cf["blocks"][-1] > cf["peak"]:
                    cf["peak"] = cf["blocks"][-1]
                    cf["peak_line"] = ln
                idx += 1
                continue
            count = 0
            j = idx + 1
            while j < nt:
                if tokens[j][0] == "ID":
                    count += 1
                    j += 1
                    if j < nt and tokens[j][1] == ",":
                        j += 1
                    else:
                        break
                else:
                    break
            cf["blocks"][-1] += count
            if cf["blocks"][-1] > cf["peak"]:
                cf["peak"] = cf["blocks"][-1]
                cf["peak_line"] = ln
            idx = j
            continue
        if typ == "KW" and val == "for":
            j = idx + 1
            lvc = 0
            while j < nt and not (tokens[j][0] == "KW" and tokens[j][1] in ("in", "do")) and tokens[j][1] != "=":
                if tokens[j][0] == "ID":
                    lvc += 1
                j += 1
            cf["struct"].append(("for", lvc, ln))
        elif typ == "KW" and val in ("while", "if"):
            cf["struct"].append((val, 0, ln))
        elif typ == "KW" and val == "then":
            cf["blocks"].append(cf["blocks"][-1])
        elif typ == "KW" and val in ("elseif", "else"):
            if len(cf["blocks"]) > 1:
                cf["blocks"].pop()
            if val == "else":
                cf["blocks"].append(cf["blocks"][-1])
        elif typ == "KW" and val == "do":
            if cf["struct"] and cf["struct"][-1][0] in ("for", "while"):
                kind, lvc, sln = cf["struct"].pop()
                cf["struct"].append(("loop", 0, sln))
                extra = 3 if kind == "for" else 0
                cf["blocks"].append(cf["blocks"][-1] + lvc + extra)
            else:
                cf["struct"].append(("do", 0, ln))
                cf["blocks"].append(cf["blocks"][-1])
            if cf["blocks"][-1] > cf["peak"]:
                cf["peak"] = cf["blocks"][-1]
                cf["peak_line"] = ln
        elif typ == "KW" and val == "repeat":
            cf["struct"].append(("repeat", 0, ln))
            cf["blocks"].append(cf["blocks"][-1])
        elif typ == "KW" and val == "until":
            if cf["struct"] and cf["struct"][-1][0] == "repeat":
                cf["struct"].pop()
            if len(cf["blocks"]) > 1:
                cf["blocks"].pop()
        elif typ == "KW" and val == "end":
            if cf["struct"] and cf["struct"][-1][0] in ("if", "do", "loop"):
                cf["struct"].pop()
                if len(cf["blocks"]) > 1:
                    cf["blocks"].pop()
            elif len(frames) > 1:
                f = frames.pop()
                all_peaks.append((f["peak"], f["line"], f["peak_line"], f["name"]))
            else:
                raise AssertionError(f"UNMATCHED end in {path} at L{ln}")
        idx += 1

    f0 = frames[0]
    all_peaks.append((f0["peak"], 1, f0["peak_line"], "<file>"))
    if f0["struct"]:
        raise AssertionError(f"UNCLOSED struct at EOF in {path}: {f0['struct']}")
    all_peaks.sort(reverse=True)
    return all_peaks


def check_lua_ternary_traps(txt, label):
    """Detect Lua 5.1 `cond and <bool-or-falsy> or <fallback>` traps where false/nil middle falls through."""
    for li, raw in enumerate(txt.splitlines(), 1):
        s = re.sub(r"--.*$", "", raw)
        s = re.sub(r'"(?:\\.|[^"\\])*"', '""', s)
        s = re.sub(r"'(?:\\.|[^'\\])*'", "''", s)
        st = s.strip()
        if not st or st.startswith(("if ", "elseif ", "while ", "until ")):
            continue
        if re.search(r"\band\s+(?:false|nil)\s+or\b", s):
            raise AssertionError(f"Lua 5.1 falsy ternary trap at {label}:{li}: {raw.strip()}")
        for m in re.finditer(r"\band\s*\(", s):
            start = m.end() - 1
            depth = 0
            end = -1
            for j in range(start, len(s)):
                if s[j] == "(":
                    depth += 1
                elif s[j] == ")":
                    depth -= 1
                    if depth == 0:
                        end = j
                        break
            if end == -1:
                continue
            inner = s[start + 1 : end]
            after = s[end + 1 :]
            m_or = re.match(r"\s+or\s+([A-Za-z0-9_(\.]+)", after)
            if not m_or or m_or.group(1) in ("false", "nil"):
                continue
            if re.search(r"==|~=|<=|>=|<|>|\bnot\b", inner):
                raise AssertionError(
                    f"Lua 5.1 boolean ternary trap (use if/else) at {label}:{li}: {raw.strip()}"
                )


def check_shadowed_top_locals(txt, label):
    """Catch accidental duplicate/shadowed file-scope `local` declarations."""
    seen = {}
    block_stack = [{}]
    for li, raw in enumerate(txt.splitlines(), 1):
        if raw.startswith("--"):
            continue
        if re.match(r"^do\b", raw):
            block_stack.append({})
            continue
        if re.match(r"^end\b", raw) and len(block_stack) > 1:
            block_stack.pop()
            continue
        m = re.match(r"^local\s+function\s+([A-Za-z_][A-Za-z0-9_]*)", raw)
        names = [m.group(1)] if m else []
        if not names:
            m2 = re.match(r"^local\s+([A-Za-z_][A-Za-z0-9_,\s]+?)(?:\s*=|\s*$|--)", raw)
            if m2:
                names = [
                    nm.strip() for nm in m2.group(1).split(",")
                    if nm.strip() and re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", nm.strip())
                ]
        cur_scope = block_stack[-1]
        for nm in names:
            if nm == "_":
                continue
            for scope in block_stack:
                if nm in scope:
                    raise AssertionError(
                        f"Shadowed top-level local '{nm}' at {label}:{li} (first declared at L{scope[nm]})"
                    )
            cur_scope[nm] = li


COMMON_LOCAL_ALIASES = (
    "math_floor", "math_max", "math_min", "math_abs", "math_ceil",
    "math_sqrt", "math_atan2", "string_format", "str_format",
)


def check_undefined_local_aliases(txt, label):
    """Catch calls to common local aliases like math_min that were never declared local in the file."""
    no_cmt = re.sub(r"--[^\n]*", "", txt)
    no_str = re.sub(r'"(?:\\.|[^"\\])*"', '""', no_cmt)
    no_str = re.sub(r"'(?:\\.|[^'\\])*'", "''", no_str)
    for alias in COMMON_LOCAL_ALIASES:
        if re.search(r"(?<![.\w:])\b" + alias + r"\b", no_str):
            if not re.search(r"\blocal\s+(?:function\s+)?(?:[A-Za-z0-9_,\s]*\b)?" + alias + r"\b", no_str):
                raise AssertionError(f"Undefined local alias '{alias}' used in {label} (missing `local {alias} = ...`)")


def read_toc_lua_files(root, toc_name):
    toc_path = os.path.join(root, toc_name)
    out = []
    for raw in open(toc_path, encoding="utf-8").read().splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.endswith(".lua"):
            fp = os.path.join(root, line)
            if not os.path.isfile(fp):
                raise AssertionError(f"Missing Lua file listed in {toc_name}: {line}")
            out.append(line)
    return out


ALLOWED_GLOBALS = {
    "AttuneParser": {
        "AttuneParser", "AttuneParserDB",
        "SLASH_ATTUNEPARSER1", "SLASH_ATTUNEPARSER2", "SLASH_ATTUNEPARSER3",
    },
    "TalorianTP": {
        "TalorianTP", "TalorianTP_DB", "TalorianLootDB",
        "SLASH_TALORIANTP1", "SLASH_TALORIANTP2",
        "BINDING_HEADER_TALORIAN_HEADER",
        "BINDING_NAME_TALORIAN_TP_CURRENT", "BINDING_NAME_TALORIAN_TP_ICC",
        "BINDING_NAME_TALORIAN_TP_TOC", "BINDING_NAME_TALORIAN_TP_RS",
        "BINDING_NAME_TALORIAN_TP_NAXX", "BINDING_NAME_TALORIAN_RESET_CD",
        "BINDING_NAME_TALORIAN_MODE_BUFF", "BINDING_NAME_TALORIAN_MODE_BANK",
        "TalorianTP_ToggleMacroForDest", "TalorianTP_CreateMacro_TopRaids",
        "TalorianTP_Delete_TopRaids", "TalorianTP_CreateMacro_Buffer",
        "TalorianTP_DeleteAllTalorianMacros", "TalorianTP_SetTarget",
        "TalorianTP_SetMode", "TalorianTP_SetAndGo", "TalorianTP_SetModeAndGo",
        "TalorianTP_SetRaidDiff", "TalorianTP_SetDungeonDiff",
        "TalorianTP_ResetAllCD", "TalorianTP_StartKeyCapture",
        "TalorianTP_GetItemForgeInfo", "TalorianTP_ScanAbsorbedItems",
        "TalorianTP_PrintAnalysisToChat", "TalorianTP_RefreshAnalysisLive",
        "TalorianTP_OpenAnalysisForZone", "TalorianTP_ToggleAnalysisWindow",
        "TalorianTP_SelectZone", "TalorianTP_RefreshTopLive",
        "TalorianTP_ToggleTopWindow", "TalorianTP_RefreshAuctionHelper",
        "TalorianTP_ResetAuctionPos",
    },
}

_LUA51_DUMPER = None
_LUA51_DUMPER_INIT = False


def _get_lua51_dumper():
    global _LUA51_DUMPER, _LUA51_DUMPER_INIT
    if _LUA51_DUMPER_INIT:
        return _LUA51_DUMPER
    _LUA51_DUMPER_INIT = True
    try:
        from lupa import lua51
        rt = lua51.LuaRuntime(encoding=None)
        _LUA51_DUMPER = rt.eval(
            b"function(s) local fn, err = loadstring(s); if not fn then error(err) end; return string.dump(fn) end"
        )
    except Exception:
        _LUA51_DUMPER = None
    return _LUA51_DUMPER


def _scan_lua51_setglobals(bc):
    assert bc[:4] == b"\x1bLua"
    pos = 12
    int_sz, size_t, num_sz = bc[7], bc[8], bc[10]

    def read_int():
        nonlocal pos
        v = struct.unpack_from("<I", bc, pos)[0]
        pos += int_sz
        return v

    def read_str():
        nonlocal pos
        sz = struct.unpack_from("<Q" if size_t == 8 else "<I", bc, pos)[0]
        pos += size_t
        if sz == 0:
            return None
        s = bc[pos : pos + sz - 1].decode("utf-8", errors="replace")
        pos += sz
        return s

    sets = []

    def read_proto():
        nonlocal pos
        read_str()
        line_def = read_int()
        read_int()
        pos += 4
        ncode = read_int()
        code = [struct.unpack_from("<I", bc, pos + i * 4)[0] for i in range(ncode)]
        pos += ncode * 4
        nk = read_int()
        consts = []
        for _ in range(nk):
            t = bc[pos]
            pos += 1
            if t == 0:
                consts.append(None)
            elif t == 1:
                consts.append(bool(bc[pos]))
                pos += 1
            elif t == 3:
                consts.append(struct.unpack_from("<d", bc, pos)[0])
                pos += num_sz
            elif t == 4:
                consts.append(read_str())
            else:
                raise ValueError(f"Unknown Lua 5.1 const type {t}")
        for _ in range(read_int()):
            read_proto()
        nlines = read_int()
        lines = [struct.unpack_from("<I", bc, pos + i * 4)[0] for i in range(nlines)]
        pos += nlines * 4
        for _ in range(read_int()):
            read_str()
            read_int()
            read_int()
        for _ in range(read_int()):
            read_str()
        for idx, ins in enumerate(code):
            if (ins & 0x3F) == 7:  # OP_SETGLOBAL
                bx = (ins >> 14) & 0x3FFFF
                ln = lines[idx] if idx < len(lines) else line_def
                sets.append((ln, consts[bx]))

    read_proto()
    return sets


def check_global_leaks(raw_bytes, text, label, addon_name):
    dumper = _get_lua51_dumper()
    if dumper is None:
        # Fallback heuristic when lupa.lua51 is absent: catch bare `_, ... =` without outer `local _`
        for li, line in enumerate(text.splitlines(), 1):
            s = line.strip()
            if not s or s.startswith("--") or s.startswith(("local ", "for ", "if ", "elseif ", "while ", "return ")):
                continue
            if re.match(r"^_(?:\s*,\s*[A-Za-z_]\w*)*\s*=(?!=)", s):
                raise AssertionError(f"Global `_` taint leak (missing `local`) at {label}:{li}: {s[:90]}")
        return
    allowed = ALLOWED_GLOBALS.get(addon_name, set())
    bc = dumper(raw_bytes)
    bad = [(ln, gname) for ln, gname in _scan_lua51_setglobals(bc) if gname not in allowed]
    if bad:
        raise AssertionError(f"Undeclared global write (taint risk) in {label}: {bad[:6]}")


def audit_addon(root, name, check_lua_files, quiet=False):
    module_peaks = {}
    for fn in sorted(os.listdir(root)):
        fp = os.path.join(root, fn)
        if not os.path.isfile(fp):
            continue
        raw = open(fp, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            raise AssertionError(f"UTF-8 BOM found: {name}/{fn}")
        if fn.endswith((".lua", ".xml", ".toc")):
            txt = raw.decode("utf-8")
            bad = [(i + 1, c, hex(ord(c))) for i, l in enumerate(txt.splitlines()) for c in l if ord(c) > 0x04FF]
            if bad:
                raise AssertionError(f"Chars > 0x04FF in {name}/{fn}: {bad[:5]}")
            if fn.endswith(".toc") and "Bindings.xml" in txt:
                raise AssertionError(f"Bindings.xml listed in toc: {name}/{fn}")
            if fn.endswith(".lua"):
                if "C_Timer" in txt:
                    raise AssertionError(f"C_Timer found in {name}/{fn}")
                if ":SetShown(" in txt:
                    raise AssertionError(f":SetShown( found in {name}/{fn}")
                for li, line in enumerate(txt.splitlines(), 1):
                    if "GameTooltip:" in line and "\u00b7" in line:
                        raise AssertionError(f"Middle-dot U+00B7 in GameTooltip (FRIZQT lacks glyph -> '?') at {name}/{fn}:{li}")
                    if "||r" in line:
                        raise AssertionError(f"Broken WoW color escape '||r' (renders literal '|r') at {name}/{fn}:{li}")
                    if "tonumber(GetNumAuctionItems(" in line:
                        raise AssertionError(f"Multi-return tonumber(GetNumAuctionItems(...)) without extra parens at {name}/{fn}:{li}")
                check_delimiters(txt, f"{name}/{fn}")
                check_string_format(txt, f"{name}/{fn}")
                check_lua_ternary_traps(txt, f"{name}/{fn}")
                check_shadowed_top_locals(txt, f"{name}/{fn}")
                check_undefined_local_aliases(txt, f"{name}/{fn}")
                check_global_leaks(raw, txt, f"{name}/{fn}", name)
    for fn in check_lua_files:
        fp = os.path.join(root, fn)
        peaks = lua51_top_locals(fp)
        max_loc = peaks[0][0]
        assert max_loc < 195, f"Lua 5.1 local register overflow risk in {name}/{fn}: {peaks[0]}"
        module_peaks[f"{name}/{fn}"] = {"peak": max_loc, "scope": peaks[0][3]}
        if not quiet:
            print(f"LOCALS OK {name}/{fn}: peak={max_loc} ({peaks[0][3]})")
    return module_peaks


def verify_release_signatures(ap_root, tdir=None):
    """Verify RSA-1024 (RSASSA-PKCS1-v1_5 + SHA-256) VERSION_SIG using only the embedded public key."""
    ui_txt = open(os.path.join(ap_root, "AttuneParser_UI.lua"), encoding="utf-8").read()
    m_pub = re.search(r'AP\.VERSION_PUBKEY_HEX\s*=\s*"([0-9a-fA-F]{256})"', ui_txt)
    if not m_pub:
        raise AssertionError("AP.VERSION_PUBKEY_HEX (256 hex chars) missing in AttuneParser_UI.lua")
    pub_n = int(m_pub.group(1), 16)
    asn1 = bytes.fromhex("3031300d060960864801650304020105000420")

    def check_one(addon_dir, toc_name, lua_name, prefix, ver_pat, sig_pat):
        toc_txt = open(os.path.join(addon_dir, toc_name), encoding="utf-8").read()
        lua_txt = open(os.path.join(addon_dir, lua_name), encoding="utf-8").read()
        m_toc = re.search(r'^##\s*Version:\s*([^\r\n]+)', toc_txt, re.M)
        m_ver = re.search(ver_pat, lua_txt)
        m_sig = re.search(sig_pat, lua_txt)
        if not m_toc or not m_ver or not m_sig:
            raise AssertionError(f"Missing Version or VERSION_SIG in {addon_dir}/{lua_name}")
        toc_ver = m_toc.group(1).strip()
        lua_ver = m_ver.group(1).strip()
        sig_b64 = m_sig.group(1).strip()
        if toc_ver != lua_ver:
            raise AssertionError(f"TOC/Lua version mismatch in {lua_name}: toc={toc_ver} lua={lua_ver}")
        if len(sig_b64) != 171:
            raise AssertionError(f"Invalid VERSION_SIG length in {lua_name}: {len(sig_b64)} (expected 171)")
        sig_bytes = base64.urlsafe_b64decode(sig_b64 + "=")
        if len(sig_bytes) != 128:
            raise AssertionError(f"Decoded VERSION_SIG length != 128 in {lua_name}")
        em = pow(int.from_bytes(sig_bytes, "big"), 65537, pub_n).to_bytes(128, "big")
        digest = hashlib.sha256(f"WOWPRIME-VER-V1|{prefix}|{lua_ver}".encode("utf-8")).digest()
        expected = b"\x00\x01" + (b"\xff" * 74) + b"\x00" + asn1 + digest
        if em != expected:
            raise AssertionError(f"RSA-1024 VERSION_SIG verification FAILED for {prefix} v{lua_ver} in {lua_name} (run sign_prime_addons.py)")

    check_one(
        ap_root, "AttuneParser.toc", "AttuneParser.lua", "AP_VER",
        r'AP\.VERSION\s*=\s*"([^"]+)"', r'AP\.VERSION_SIG\s*=\s*"([^"]+)"',
    )
    if tdir:
        check_one(
            tdir, "TalorianTP.toc", "TalorianTP.lua", "TTP_VER",
            r'local\s+TALORIAN_VERSION\s*=\s*"([^"]+)"', r'TalorianTP\.VERSION_SIG\s*=\s*"([^"]+)"',
        )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--talorian-dir", default=None)
    parser.add_argument("--quiet", action="store_true", help="Print single-line summary on success")
    parser.add_argument("--json-summary", default=None, help="Write structured JSON summary to path")
    args = parser.parse_args()

    t0 = time.perf_counter()
    summary = {"ok": False, "elapsed_sec": 0.0, "modules": {}, "max_locals": 0, "max_module": "", "error": None}
    try:
        ap_files = [
            fn for fn in read_toc_lua_files(AP_ROOT, "AttuneParser.toc")
            if not fn.startswith("AttuneParser_Data")
        ]
        summary["modules"].update(audit_addon(AP_ROOT, "AttuneParser", ap_files, quiet=args.quiet))
        tdir = find_talorian_dir(args.talorian_dir)
        if tdir:
            ttp_files = [
                fn for fn in read_toc_lua_files(tdir, "TalorianTP.toc")
                if fn != "TalorianLootDB.lua"
            ]
            summary["modules"].update(audit_addon(tdir, "TalorianTP", ttp_files, quiet=args.quiet))
        elif not args.quiet:
            print("TalorianTP sibling directory not found; skipped cross-addon static check.")
        verify_release_signatures(AP_ROOT, tdir)
        for mod, info in summary["modules"].items():
            if info["peak"] > summary["max_locals"]:
                summary["max_locals"] = info["peak"]
                summary["max_module"] = mod
        summary["ok"] = True
        summary["elapsed_sec"] = round(time.perf_counter() - t0, 2)
        if args.quiet:
            print(f"STATIC_OK: {len(summary['modules'])} modules, max_locals={summary['max_locals']}/195 ({summary['max_module']}), {summary['elapsed_sec']}s")
        else:
            print("STATIC CHECKS PASSED")
    except Exception as exc:
        summary["elapsed_sec"] = round(time.perf_counter() - t0, 2)
        summary["error"] = str(exc)
        if args.json_summary:
            with open(args.json_summary, "w", encoding="utf-8") as fh:
                json.dump(summary, fh, ensure_ascii=False, indent=2)
        raise
    if args.json_summary:
        with open(args.json_summary, "w", encoding="utf-8") as fh:
            json.dump(summary, fh, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
