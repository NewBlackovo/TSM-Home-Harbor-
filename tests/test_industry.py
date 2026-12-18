import unittest
from pathlib import Path
from xml.etree import ElementTree as ET

from tools.industry import check_lines, load, render, unique
from tools.production import production_index

ROOT = Path(__file__).resolve().parents[1]


class IndustryTests(unittest.TestCase):
    def setUp(self):
        self.lines = load(ROOT, "industry")
        self.plan = production_index()
        self.approved = load(ROOT, "approved")["products"]

    def test_no_implicit_approval(self):
        self.lines[0]["products"]["tsm_test"] = 1
        with self.assertRaisesRegex(ValueError, "Unapproved"):
            check_lines(self.lines, self.approved)

    def test_no_unpaid_batches(self):
        key = next(iter(self.lines[0]["products"]))
        self.lines[0]["products"][key] = 0
        with self.assertRaisesRegex(ValueError, "lot count"):
            check_lines(self.lines, self.approved)

    def test_duplicate_json_keys(self):
        with self.assertRaisesRegex(ValueError, "Duplicate JSON"):
            unique([("a", 1), ("a", 2)])

    def test_no_forward_or_cyclic_dependency(self):
        self.lines[1]["needs"] = ["armory"]
        with self.assertRaisesRegex(ValueError, "prerequisite"):
            check_lines(self.lines, self.approved)

    def test_no_node_overlap(self):
        self.lines[2]["category"] = self.lines[1]["category"]
        with self.assertRaisesRegex(ValueError, "Overlapping"):
            check_lines(self.lines, self.approved)

    def test_research_branches(self):
        nodes = ET.fromstring(render()["Technologies.xml"])
        requirements = {}
        for node in nodes:
            req = node.find("Prerequisite")
            if req is not None:
                self.assertEqual(req.get("comparison"), "and")
            requirements[node.get("identifier")] = (set(req.get("identifiers").split(","))
                                                   if req is not None else set())
        start = {"tsmhh_outfit"}
        self.assertEqual({key for key, pre in requirements.items() if not pre}, start)
        self.assertEqual({key for key, pre in requirements.items() if pre == start}, {"tsmhh_forming"})
        def ancestors(node):
            return requirements[node].union(*(ancestors(p) for p in requirements[node]))
        for key in requirements:
            if key not in start:
                self.assertTrue(start <= ancestors(key))
        self.assertTrue({"tsmhh_armor", "tsmhh_accessories", "tsmhh_armament"} <=
                        ancestors("tsmhh_armory"))
        self.assertEqual(nodes.find("./Technology[@identifier='tsmhh_armory']").get("tier"), "advanced")

    def test_stock_path(self):
        items = ET.fromstring(render()["Items.xml"])
        recipes = items.findall(".//ConvertItem")
        prep = [r for r in recipes if r.get("resource") == "goods_mining"]
        self.assertEqual(len(prep), 1)
        lot = prep[0].find("ProducedItem").get("item")
        self.assertIsNotNone(items.find(f"Item[@identifier='{lot}']"))
        outputs = []
        for recipe in recipes:
            if recipe in prep:
                continue
            self.assertEqual(recipe.get("resource"), prep[0].get("OutputResource"))
            self.assertEqual(recipe.get("OutputResource"), recipe.get("resource"))
            inputs = {node.get("item") for node in recipe.findall("ConsumedItem")}
            self.assertTrue(inputs and inputs <= {lot, *self.plan["recipes"]})
            output = recipe.find("ProducedItem").get("item")
            self.assertEqual(recipe.find("Requirement").get("item"), output)
            outputs.append(output)
        self.assertEqual(outputs.count("tsm_metalcrate"), 1)
        outputs.remove("tsm_metalcrate")
        self.assertCountEqual(outputs, self.plan["recipes"].keys())
        self.assertEqual(len(outputs), 172)

    def test_all_unlocks_reachable(self):
        self.assertEqual(len(self.plan["lines"]), 36)
        paths = {}
        for line in self.plan["lines"]:
            path = {line["key"]}
            for pre in line["needs"]:
                path |= paths[pre]
            self.assertIn("outfit", path)
            paths[line["key"]] = path
        self.assertTrue({"optics", "rifles", "armory"} <= paths["marksman"])
        self.assertTrue({"breach", "precision", "sustained"} <= paths["heavy"])
        self.assertEqual(sum(line["points"] for line in self.plan["lines"]), 339)

    def test_unreviewed_source(self):
        next(iter(self.approved.values()))["signature"] = "missing"
        with self.assertRaisesRegex(ValueError, "source review"):
            check_lines(self.lines, self.approved)

    def test_no_talent_or_abandoned_outputs(self):
        for key in ("rsmagazine", "grenade_fire", "bulletproof", "old_uniform",
                    "old_vest", "beret", "trashcan", "plastic", "item_box", "renou"):
            self.assertNotIn("tsm_" + key, self.approved)

    def test_no_same_row_prerequisite(self):
        self.lines[2]["needs"] = ["cargo"]
        with self.assertRaisesRegex(ValueError, "Non-ascending"):
            check_lines(self.lines, self.approved)

    def test_catalog_assignment(self):
        xml = ET.fromstring(render()["Items.xml"])
        groups = {entry.get("identifier"): group.get("identifier")
                  for group in xml.findall(".//Category") for entry in group}
        self.assertEqual(len(groups), 37)
        for line in self.plan["lines"]:
            self.assertEqual(groups["tsmhh_" + line["key"] + "_bench"], line["catalog"])

    def test_all_projects_cost_and_cap(self):
        for path in ("Items.xml", "Map/RoomItems.xml"):
            xml = ET.fromstring(render()[path])
            recipes = {r.find("ProducedItem").get("item"): r for r in xml.iter("ConvertItem")}
            for product, spec in self.plan["recipes"].items():
                rec = recipes[product]
                self.assertEqual({n.get("item"): int(n.get("amount")) for n in rec.findall("ConsumedItem")},
                                 spec["inputs"])
                room = spec["cap"] - spec["amount"]
                self.assertEqual(rec.find("Requirement").attrib,
                                 {"item": product, "condition": f"lte {room}" if room else "eq 0"})
                self.assertEqual(rec.find("ProducedItem").get("Amount"), str(spec["amount"]))
