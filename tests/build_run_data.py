"""Build the Hardmode solo forecast from local reference exports (no player records).

Usage: python tests/build_run_data.py EXPORT_DIR
roots.tsv: top zone, map, kind (1 NPC/2 chest), entry, atlas mode mask,
boss flag, four template loot ids (normal and difficulty_entry_1..3), name.
loot.tsv: kind (3 for reference), loot id, item, reference, chance, group,
loot mode, min, max, quest required, quality, class, inventory type.
spawn.tsv: NPC entry, map, combined spawnMask of static spawns.
cond.tsv: conditions source type (1/4/10), source group, item, condition, value1, negative.
ench.tsv: entry, enchantment, chance from item_enchantment_template in load order.
"""
from collections import defaultdict, namedtuple
from pathlib import Path
import math
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
Loot = namedtuple("Loot", "kind entry item ref chance group mode lo count quest quality cls inv")
# Ordinary encounter rewards only. Do not stack alternative encounters,
# tribute/timed caches or two sides of the same encounter.
SKIP = {175245, 160836, 161495, 179564, 186648, 186667, 195665, 195669,
        194200, 194201, 194313, 194327, 194331, 194957, 194958,
        15543, 15544, 15511, 32867, 23035, 22930}
# Event scripts select mutually exclusive encounters. Tuples within one
# alternative are simultaneous (Romulo and Julianne have distinct tables).
EVENTS = {
    3457: (1, ((17521,), (17533, 17534), (18168,))),
    4415: (2, tuple((i,) for i in (29266, 29312, 29313, 29314, 29315, 29316))),
    4723: (1, ((195323, 195324), (195374, 195375))),
}
NORMAL = {195323, 195374, 185168, 190663, 191349, 190586, 201710, 195709}
HEROIC = {195324, 195375, 185169, 193597, 193603, 193996, 202336, 195710}


def equipment(row):
    return (2 <= row.quality <= 4 and row.cls in (2, 4) and row.inv not in (0, 18)
            and row.item != 49888 and not row.quest)


def sources(roots, spawns):
    by_mode = defaultdict(dict)
    for row in roots:
        zone, map_id, kind, entry, mask, boss, *ids = map(int, row[:10])
        if entry in SKIP or (kind == 1 and not boss):
            continue
        if kind == 2:
            mask = 1 if entry in NORMAL else 2 if entry in HEROIC else mask or 1
            ids = [ids[0] if mask & (1 << i) else 0 for i in range(4)]
        elif entry == 29932:  # Eck's door opens only on heroic Gundrak.
            ids = [0, ids[0], 0, 0]
        elif (entry, map_id) in spawns:
            ids = [loot if spawns[entry, map_id] & (1 << i) else 0 for i, loot in enumerate(ids)]
        for mode, loot in enumerate(ids, 1):
            if loot:
                by_mode[zone, mode][kind, loot] = entry
    return by_mode


def chances(pool, attempts):
    # LootGroupInvalidSelector removes an equipment item after its first drop.
    if not any(map(equipment, pool)):
        return {}
    if all(not r.chance and r.cls in (2, 4) for r in pool):
        return {r.item: min(1, attempts / len(pool)) for r in pool if equipment(r)}
    states = {frozenset(): 1}
    result = defaultdict(float)
    for _ in range(attempts):
        next_states = defaultdict(float)
        for seen, mass in states.items():
            left, equal, choices = 1, [], []
            for r in pool:
                if r.item in seen:
                    continue
                if r.chance:
                    p = min(left, r.chance / 100)
                    choices.append((r, p))
                    left -= p
                else:
                    equal.append(r)
            if equal:
                choices += [(r, left / len(equal)) for r in equal]
            else:
                next_states[seen] += mass * left
            for r, p in choices:
                if equipment(r):
                    result[r.item] += mass * p
                next_states[seen | {r.item}] += mass * p
        states = next_states
    return result


def distribution(data, source, mask, vip, raid25=False):
    direct, calls, pools = {}, defaultdict(list), {}
    # A direct entry after a reference is not checked by the group selector.
    extra = []
    def visit(key, group=0, gate=1, count=1):
        for r in data[key]:
            if not r.mode & mask or (group and (r.group != group or r.ref)):
                continue
            if r.ref:
                assert count == 1 or gate == 1
                for _ in range(count):
                    visit((3, r.ref), r.group, gate * min(1, (r.chance + vip) / 100), r.count)
            elif r.group:
                pools.setdefault((key, r.group), {})[r.item] = r
            elif equipment(r):
                assert count == 1 and r.count == 1, r
                scaled = r.chance < 100
                p = (r.chance + vip) / 100 * (.75 if r.quality == 2 else .6) if scaled else 1
                assert not scaled or p * 1.3 < 1 or gate == 1
                assert r.item not in direct
                direct[r.item] = (gate * p, scaled)
        for k in pools:
            if k[0] == key and (not group or group == k[1]):
                calls[k].append((gate, count))
    visit(source)
    previous = {}
    for key, rolls in calls.items():
        counts = {0: 1}
        for gate, count in rolls:
            following = defaultdict(float)
            for n, mass in counts.items():
                following[n] += mass * (1 - gate)
                following[n + count] += mass * gate
            counts = following
        probabilities = defaultdict(float)
        for n, mass in counts.items():
            if n and mass:
                pool = list(pools[key].values())
                # Reject future mixed repeated 25-player rolls, where a token
                # may repeat three times but a piece of equipment only once.
                if raid25 and n > 1 and any(map(equipment, pool)):
                    assert all(r.cls in (2, 4) for r in pool), key
                for item, p in chances(pool, n).items():
                    probabilities[item] += mass * p
        # Molten Core: one reference pick precedes the boss's own group.
        # Remove that pick from the second uniform pool, then marginalise.
        overlap = probabilities.keys() & previous.keys()
        if overlap:
            assert rolls == [(1, 1)] and len({previous[i] for i in overlap}) == 1
            assert all(equipment(r) and not r.chance for r in pools[key].values())
            size = len(probabilities)
            mass = sum(direct[i][0] for i in overlap)
            for i in probabilities:
                same = direct[i][0] if i in overlap else 0
                probabilities[i] = same + (1 - mass) / size + (mass - same) / (size - 1)
        for item, p in probabilities.items():
            if item in direct and item not in previous:
                assert source == (1, 11583) and item == 19364
                extra.append((item, direct[item]))
            if rolls == [(1, 1)]:
                previous[item] = key
            direct[item] = (p, False)
    return sorted(list(direct.items()) + extra)


def weights(rows, used, root=ROOT):
    text = (root / "AttuneParser_DataGains.lua").read_text("utf-8-sig")
    groups = text.split("H.group = {")[1].split("}")[0]
    needed = {int(g) for k, g in re.findall(r"\[(\d+)\]=(-?\d+)", groups) if int(k) in used}
    ench = defaultdict(list)
    for entry, spell, chance in rows:
        ench[int(entry)].append((int(spell), float(chance)))
    for group in sorted(needed):
        choices = ench[abs(group)]
        total = sum(p for _, p in choices)
        assert total > 0
        residual = max(0, 100 - total)
        last_roll = math.floor(total * 100) + 1
        left, cursor, result = 100, 0, {}
        for spell, p in choices:
            a = min(last_roll + 1, math.ceil(cursor) * 100)
            cursor += p
            b = min(last_roll + 1, math.ceil(cursor) * 100)
            value = min(left, p) + residual * (b - a) / (last_roll + 1)
            left -= min(left, p)
            result[-spell if group < 0 else spell] = value / 100
        remaining = 1 - sum(result.values())
        if remaining > 1e-10:
            result[0] = remaining
        values = ",".join(f"{s},{p:.12g}" for s, p in sorted(result.items()) if p)
        yield f"    [{group}]={{{values}}},"


def main(directory, root=ROOT):
    def rows(name):
        return [r.split("\t") for r in (directory / (name + ".tsv")).read_text("utf-8").splitlines()]
    kinds = {1: 1, 4: 2, 10: 3}
    conditional = {(kinds[int(s)], int(g), int(i)) for s, g, i, *_ in rows("cond")}
    data = defaultdict(list)
    for row in rows("loot"):
        item = Loot(*(float(v) if i == 4 else int(v) for i, v in enumerate(row)))
        # Conditional rewards remain in the denominator of their pool.
        if (item.kind, item.entry, item.item) in conditional:
            item = item._replace(quest=1)
        data[item.kind, item.entry].append(item)
    runs, used = defaultdict(dict), set()
    spawns = {(int(e), int(m)): int(mask) for e, m, mask in rows("spawn")}
    raid25_zones = {2159, 3456, 4273, 4493, 4500, 4603, 4722, 4812, 4987}
    for (zone, mode), bosses in sorted(sources(rows("roots"), spawns).items()):
        picks, alternatives = EVENTS.get(zone, (0, ()))
        event = {e: idx for idx, alt in enumerate(alternatives) for e in alt}
        raid25 = zone in raid25_zones and mode in (2, 4)
        for slot in (range(1, 5) if zone == 6125 else [mode]):
            mask = 1 << (slot - 1) if zone == 6125 else 1
            batches, n = defaultdict(list), 0
            event_items = defaultdict(dict)
            for source in sorted(bosses):
                alternative = event.get(bosses[source])
                normal, vip = (distribution(data, source, mask, bonus, raid25) for bonus in (0, 5))
                assert len(normal) == len(vip)
                if not normal:
                    continue
                if alternative is None:
                    n += 1
                for (item, (p, scaled)), (other, (v, flag)) in zip(normal, vip):
                    assert item == other and flag == scaled
                    if p or v:
                        if alternative is None:
                            batches[p, v, int(scaled)].append(item)
                        else:
                            assert not scaled and alternative not in event_items[item]
                            event_items[item][alternative] = (p, v)
                        used.add(item)
            if event_items:
                n += picks
                for item, options in sorted(event_items.items()):
                    # Two different Violet Hold choices never share an item.
                    assert picks == 1 or len(options) == 1
                    p, v = (sum(pair[j] for pair in options.values()) * picks / len(alternatives)
                            for j in (0, 1))
                    batches[p, v, 0].append(item)
            if n:
                runs[zone][slot] = n, batches
    lines = ["-- Generated Hardmode solo drop marginals. See tests/build_run_data.py.",
             "local AP = _G.AttuneParser", "if not AP.isHardmode then return end",
             "AP.Data.runWeights = {", *weights(rows("ench"), used, root), "}",
             "-- Zone / mode / batches: base, VIP, scales with absorption, equipment ids.",
             "AP.Data.runLoot = {"]
    for zone, modes in sorted(runs.items()):
        lines.append(f"    [{zone}]={{")
        for slot, (n, batches) in modes.items():
            lines.append(f"        [{slot}]={{sources={n},")
            for (p, v, scaled), items in sorted(batches.items()):
                for i in range(0, len(items), 22):
                    ids = ",".join(map(str, items[i:i+22]))
                    lines.append(f"            {{{p:.12g},{v:.12g},{scaled},{ids}}},")
            lines.append("        },")
        lines.append("    },")
    lines.append("}")
    (root / "AttuneParser_DataRun.lua").write_bytes(("\n".join(lines)+"\n").encode())
    print(len(runs), "zones,", sum(map(len, runs.values())), "tables,", len(used), "equipment ids")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
