"""Rebuild sparse Hardmode inputs offline from numeric, whitespace-separated rows.

The first field is a record type. All remaining fields are integers.
 I  item fields in FIELDS order followed by ten stat type/value pairs
 C  obtainable item ID (other fields ignored)
 G  roll group, possible random effect ID (positive effective chance only)
 F  level, RandPropPoints for 5 slot categories x epic/rare/uncommon
 P  property ID, three enchant IDs
 S  suffix ID, three enchant IDs and their three distribution coefficients
 E  enchant ID, stat ID, amount (one row per stat effect)

Run with Python 3 and lupa, passing a local export as the only argument.
"""

from collections import defaultdict
from pathlib import Path
from types import SimpleNamespace
import sys

from lupa.lua51 import LuaRuntime

A = Path(__file__).resolve().parents[1]
FIELDS = ("id cls sub qual inv level n armor block prop suf rule mask race req fac "
          "skill rep scaling flags rank spell holiday reprank").split()
SLOTS = [(1, 4, 5, 7, 17, 20), (3, 6, 8, 10, 12), (2, 9, 11, 14, 16, 23),
         (13, 21, 22), (15, 25, 26)]
factorid = {slot: i for i, group in enumerate(SLOTS) for slot in group}


def supported(t):
    return t in (0, 1, 3, 4, 5, 6, 7, 1000) or (12 <= t <= 39 and t != 35) or 43 <= t <= 48


def catalog(root=A):
    vm = LuaRuntime()
    vm.execute('function GetRealmName() return "Hardmode" end')
    for name in ("Data", "Data2"):
        vm.execute((root / ("AttuneParser_" + name + ".lua")).read_text("utf-8-sig"))
    return {int(k): v.split("|") for k, v in vm.globals().AttuneParser.Data.Items.items()}


def build(path, root=A):
    raw = catalog(root)
    groups, ench = defaultdict(set), defaultdict(list)
    db, props, suffix, factors, cat = {}, {}, {}, {}, {}
    tables = {"P": props, "S": suffix, "F": factors, "C": cat}
    with path.open(encoding="utf-8-sig") as src:
        for line in src:
            code, key, *rest = line.split()
            k, v = int(key), list(map(int, rest))
            if code == "I":
                assert k not in db and len(v) == len(FIELDS) - 1 + 20
                r = db[k] = SimpleNamespace(**dict(zip(FIELDS, [k] + v)))
                r.stats = list(zip(v[-20::2], v[-19::2]))[:r.n]
            elif code == "G":
                groups[k].add(v[0])
            elif code == "E":
                ench[k].append(tuple(v))
            else:
                tables[code][k] = v

    out = ["-- Generated Hardmode projection inputs. See tests/build_gain_data.py.",
           "local AP = _G.AttuneParser", "if not AP.isHardmode then return end",
           "local H = {}", "AP.Data.hardmode = H"]

    def emit(field,values):
        out.append("H." + field + " = {")
        line = "    "
        for k, v in sorted(values.items()):
            token = f"[{k}]={v},"
            if len(line) + len(token) > 125:
                out.append(line)
                line = "    "
            line += token
        if line.strip():
            out.append(line)
        out.append("}")

    def array(vals):
        return "{" + ",".join(map(str, vals)) + "}"

    def factor(r):
        if r.inv in factorid and r.qual in (2, 3, 4) and r.level in factors:
            return factors[r.level][(4-r.qual)*5 + factorid[r.inv]]
        return 0

    assert raw.keys() == db.keys()
    stats, meta, masks, restrictions, rolls, random, effects = {}, {}, {}, {}, {}, {}, {}
    for k, r in db.items():
        rec = raw[k]
        source = [tuple(map(int, pair.split(":"))) for pair in rec[12].split(",") if pair]
        assert len(set(t for t, v in r.stats)) == len(r.stats), k
        if sorted(source) != sorted(r.stats):
            stats[k] = '"' + ",".join(f"{t}:{v}" for t,v in r.stats) + '"'
        if not (int(rec[7]) & 1) or list(map(int, rec[3:7])) != [r.qual, r.level, r.req, r.armor]:
            meta[k] = array((r.qual, r.level, r.req, r.armor))
        if r.mask > 0 and r.mask & 1535 != 1535 and int(rec[10]) != r.mask:
            masks[k] = r.mask
        if (r.race & 1791) != 1791 or r.skill or r.spell or r.rep:
            restrictions[k] = array((r.race, r.skill, r.rank, r.spell, r.rep, r.reprank))
        assert not r.holiday and not r.scaling
        if r.suf or r.prop > 0:
            group = -r.suf if r.suf else r.prop
            random[k] = group
            if group not in rolls:
                choices = sorted(-x if r.suf else x for x in groups[abs(group)])
                assert choices
                rolls[group] = array(choices)
                for s in choices:
                    if s in effects:
                        continue
                    payload = []
                    if s < 0:
                        row = suffix[-s]
                        for eid, coeff in zip(row[:3], row[3:]):
                            for typ, _ in ench[eid]:
                                if supported(typ):
                                    payload.extend((typ, coeff))
                    else:
                        for eid in props[s]:
                            for typ, value in ench[eid]:
                                if supported(typ):
                                    payload.extend((typ, value))
                    effects[s] = array(payload)
    emit("stats", stats)
    emit("meta", meta)
    emit("mask", masks)
    emit("requires", restrictions)
    emit("flags", {k:r.flags for k,r in db.items() if r.flags and not r.fac})
    emit("blocked", {k:1 for k,r in db.items() if r.rule == 1 or (r.level <= 1 and not r.n) or k in (44731,820522)})
    emit("fallback", {k:1 for k,r in db.items() if r.rule == 2})
    emit("block", {k:r.block for k,r in db.items() if r.block})
    emit("uncatalogued", {k:1 for k in db if k not in cat})
    emit("group", random)
    emit("factor", {k:factor(r) for k,r in db.items() if r.suf})
    emit("rolls", rolls)
    emit("effects", effects)
    (root / "AttuneParser_DataGains.lua").write_bytes(("\n".join(out)+"\n").encode("utf-8"))


if __name__ == "__main__":
    build(Path(sys.argv[1]))
