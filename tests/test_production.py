"""Production policy, graph and material conservation across all assembly branches."""
from collections import Counter
import unittest

from tools.model import LOT, ROOT, load
from tools.production import check_batches, compile_plan, condition, plan_batch, production_index


class ProductionTests(unittest.TestCase):
    def setUp(self):
        self.lines = load(ROOT, "industry")
        self.process = load(ROOT, "processes")
        self.assembly = load(ROOT, "assemblies")

    def compile(self):
        return compile_plan(self.lines, self.process, self.assembly)

    def test_durables_cannot_be_mass_produced_by_a_recipe_edit(self):
        plan = production_index()
        approved = load(ROOT, "approved")["products"]
        for field in ("amount", "cap"):
            recipe = plan["recipes"]["tsm_weaponbackpack_new"]
            recipe[field] = 2
            with self.assertRaisesRegex(ValueError, "Batch approval"):
                check_batches(plan, approved)
            recipe[field] = 1

    def test_only_reviewed_ammunition_can_stockpile(self):
        recipes = production_index()["recipes"]
        approved = load(ROOT, "approved")["products"]
        bulk = {k for k in approved if approved[k].get("batchable")}
        self.assertEqual(bulk, {k for k in approved if recipes[k]["amount"] > 1})
        self.assertEqual(Counter(recipes[k]["line"] for k in bulk),
                         dict(shotshells=7, rifleammo=7, maritime=4, heavy=2))
        self.assertTrue(all(k.startswith("tsm_kep_spear") for k in bulk
                            if recipes[k]["line"] == "maritime"))
        self.assertEqual({k for k in bulk if recipes[k]["line"] == "heavy"},
                         {"tsm_20_ammo", "tsm_b_rocket"})
        self.assertEqual(len(set(approved) - bulk), 144)

    def test_no_retired_outputs(self):
        retired = load(ROOT, "retired")["products"]
        self.assertEqual(len(retired), 14)
        self.assertFalse(set(retired) & self.compile()["recipes"].keys())

    def test_every_first_batch_can_be_made_in_display_order(self):
        plan = self.compile()
        for key, recipe in plan["recipes"].items():
            lots, steps = plan_batch(plan, key, recipe["amount"])
            stock = Counter({LOT: lots})
            for item, count, _ in steps:
                row = plan["recipes"][item]
                for k, n in row["inputs"].items():
                    stock[k] -= n * count
                    self.assertGreaterEqual(stock[k], 0, key)
                stock[item] += count * row["amount"]
                self.assertLessEqual(stock[item], row["cap"], key)
            self.assertEqual(stock.pop(LOT), 0)
            self.assertEqual(stock.pop(key), recipe["amount"])
            self.assertEqual(+stock, Counter({k: rest for k, _, rest in steps if rest}))
            self.assertEqual(lots, recipe["lots"] * recipe["amount"] +
                             sum(n * plan["recipes"][k]["lots"] for k, n in stock.items()))

    def test_shared_part_is_rounded_once(self):
        plan = self.compile()
        lots, steps = plan_batch(plan, "tsm_armor_stun")
        self.assertEqual(lots, 22)
        self.assertEqual([s for s in steps if s[0] == "tsmhh_blank"], [("tsmhh_blank", 4, 1)])
        self.assertEqual(plan_batch(plan, "tsm_general_vest", 2)[0], 8)

    def test_stock_threshold_reserves_full_batch(self):
        recipes = self.compile()["recipes"]
        self.assertEqual(condition(recipes["tsm_12_ld"]), "lte 4")
        self.assertEqual(condition(recipes["tsm_lm_m249"]), "eq 0")

    def test_missing_final_recipe(self):
        del self.assembly["recipes"]["tsm_lm_m249"]
        with self.assertRaisesRegex(ValueError, "Missing"):
            self.compile()

    def test_unknown_input(self):
        self.assembly["recipes"]["tsm_lm_m249"]["inputs"]["unknown"] = 1
        with self.assertRaisesRegex(ValueError, "Invalid input"):
            self.compile()

    def test_invalid_batch_sizes_and_caps(self):
        for qty, cap in [(True, 1), (0, 1), (2, 1), (1, 2**31)]:
            self.assembly["recipes"]["tsm_general_vest"].update(amount=qty, cap=cap)
            with self.assertRaisesRegex(ValueError, "Invalid batch"):
                self.compile()

    def test_zero_input(self):
        self.process["parts"]["tsmhh_blank"]["inputs"][LOT] = 0
        with self.assertRaisesRegex(ValueError, "Invalid input"):
            self.compile()

    def test_implicit_tech_cycle(self):
        self.process["parts"]["tsmhh_blank"]["inputs"] = {"tsmhh_circuit": 2}
        with self.assertRaisesRegex(ValueError, "cyclic"):
            self.compile()

    def test_same_station_loop(self):
        self.process["parts"]["tsmhh_blank"]["inputs"] = {"tsmhh_fabric": 2}
        with self.assertRaisesRegex(ValueError, "feed itself"):
            self.compile()

    def test_prevent_stock_stall(self):
        self.process["parts"]["tsmhh_blank"]["cap"] = 2
        with self.assertRaisesRegex(ValueError, "Stock can stall"):
            self.compile()

    def test_no_implicit_discounts(self):
        self.assembly["recipes"]["tsm_general_vest"]["inputs"][LOT] = 1
        with self.assertRaisesRegex(ValueError, "Unbalanced"):
            self.compile()

    def test_process_station_must_exist(self):
        self.process["parts"]["tsmhh_blank"]["line"] = "missing"
        with self.assertRaisesRegex(ValueError, "unassigned"):
            self.compile()
