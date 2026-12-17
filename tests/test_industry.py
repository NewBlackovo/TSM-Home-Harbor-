import unittest
from pathlib import Path
from xml.etree import ElementTree as ET

from tools.industry import check_lines, load, render, unique

ROOT = Path(__file__).resolve().parents[1]


class IndustryTests(unittest.TestCase):
    def setUp(self):
        self.lines = load(ROOT, "industry")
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
        branches = {"tsmhh_armor", "tsmhh_accessories"}
        self.assertEqual({key for key, pre in requirements.items() if not pre}, start)
        self.assertEqual({key for key, pre in requirements.items() if pre == start}, branches)
        self.assertEqual(requirements["tsmhh_armory"], branches)
        self.assertEqual(nodes.find("./Technology[@identifier='tsmhh_armory']").get("tier"), "advanced")

    def test_stock_path(self):
        items = ET.fromstring(render()["Items.xml"])
        recipes = items.findall(".//ConvertItem")
        prep = [r for r in recipes if r.get("resource") == "goods_mining"]
        self.assertEqual(len(prep), 2)
        lot = prep[0].find("ProducedItem").get("item")
        self.assertIsNotNone(items.find(f"Item[@identifier='{lot}']"))
        outputs = []
        for recipe in recipes:
            if recipe in prep:
                continue
            self.assertEqual(recipe.get("resource"), prep[0].get("OutputResource"))
            self.assertEqual(recipe.get("OutputResource"), recipe.get("resource"))
            self.assertEqual(recipe.find("ConsumedItem").get("item"), lot)
            output = recipe.find("ProducedItem").get("item")
            self.assertEqual(recipe.find("Requirement").attrib, {"item": output, "condition": "eq 0"})
            outputs.append(output)
        self.assertCountEqual(outputs, self.approved.keys())
        self.assertEqual(len(outputs), 11)
