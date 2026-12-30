"""Synthetic Hardmode loot templates. No database or running client required."""
from collections import defaultdict
import unittest
from build_ported_data import check_groups

from build_run_data import Loot, distribution, sources


def equipment(item, chance=0, group=1, **fields):
    return Loot(1, 100, item, 0, chance, group, 1, 1, 1, 0, 4, 4, 7)._replace(**fields)


def drops(rows, vip=0, mask=1, raid25=False):
    data = defaultdict(list)
    for row in rows:
        data[row.kind, row.entry].append(row)
    return dict(distribution(data, (1, 100), mask, vip, raid25))


class DropTables(unittest.TestCase):
    def test_explicit_and_equal_weights_share_one_roll(self):
        rows = [equipment(1, 40), equipment(2, 10), equipment(3), equipment(4, cls=9)]
        for vip in (0, 5):
            result = drops(rows, vip)
            self.assertEqual(result.keys(), {1, 2, 3})
            for item, chance in enumerate((.4, .1, .25), 1):
                self.assertEqual(result[item], (chance, False))

    def test_direct_and_guaranteed(self):
        rows = [equipment(1, 100, 0), equipment(2, 10, 0, quality=2), equipment(3, 10, 0)]
        result = drops(rows, 5)
        self.assertEqual(result[1], (1, False))
        self.assertAlmostEqual(result[2][0], .15 * .75)
        self.assertAlmostEqual(result[3][0], .15 * .60)
        self.assertTrue(result[2][1] and result[3][1])

    def test_references_do_not_repeat_equipment(self):
        rows = [equipment(101, 100, 0, ref=101, count=2, mode=3),
                equipment(102, 50, 0, ref=101, mode=2)]
        rows += [equipment(i, kind=3, entry=101, mode=3) for i in range(1, 5)]
        for mask, vip, expected in ((1, 5, 2), (2, 0, 2.5), (2, 5, 2.55)):
            result = drops(rows, vip, mask, raid25=True)
            self.assertEqual(len(result), 4)
            for chance, scaled in result.values():
                self.assertFalse(scaled)
                self.assertAlmostEqual(chance, expected / 4)

    def test_reference_membership_requires_matching_ids_and_flags(self):
        src = {2100206: (61445, 2101101, "shared")}
        row = "3 2101101 2100206 0 0 1 1 1 1 0 3 4 1".split()
        check_groups([row], src)
        for group in ([], [row, row], [row[:2]+["2100207"]+row[3:]], [row[:4]+["5"]+row[5:]]):
            with self.assertRaises(ValueError):
                check_groups(group, src)

    def test_reference_then_intersecting_boss_group(self):
        rows = [equipment(100, 100, ref=101), equipment(1), equipment(2),
                equipment(1, kind=3, entry=101), equipment(3, kind=3, entry=101)]
        self.assertEqual(drops(rows), {1: (.75, False), 2: (.75, False), 3: (.5, False)})

    def test_conditions_occupy_rolls_and_spawn_masks_select_mode(self):
        self.assertEqual(drops([equipment(1), equipment(2, quest=1)]), {1: (.5, False)})
        roots = [[123, 1234, 1, 444, 3, 1, 100, 101, 0, 0]]
        self.assertEqual(sources(roots, {(444, 1234): 2}), {(123, 2): {(1, 101): 444}})


if __name__ == "__main__":
    unittest.main()
