"""HH-04/06/08/09/12. Static XML contracts and model checks, never a campaign."""
from itertools import product
from pathlib import Path
from shutil import copytree
from tempfile import TemporaryDirectory
import unittest
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from tools.build import ROOT
from tools.check_peers import check, PREFIX
from tools.guide import render
from tools.industry import load, LOT


def production(path):
    result = {}
    for entry in ET.parse(ROOT / "package" / path).iter("ConvertItem"):
        if entry.get("resource") != "workstation_goods":
            continue
        key = entry.find("ProducedItem").get("item")
        result[key] = entry
    return result


def inputs(recipe):
    return {n.get("item"): int(n.get("amount")) for n in recipe.findall("ConsumedItem")}


def settle(recipe, stock):
    """Sequential XML model. A missing ingredient must leave every balance intact."""
    output, required = recipe.find("ProducedItem"), recipe.find("Requirement")
    op, threshold = required.get("condition").split()
    current = stock.get(required.get("item"), 0)
    needed = inputs(recipe)
    if not {"eq": current == int(threshold), "lte": current <= int(threshold)}[op]:
        return False
    if any(stock.get(k, 0) < v for k, v in needed.items()):
        return False
    for k, n in needed.items():
        stock[k] -= n
    stock[output.get("item")] = current + int(output.get("Amount"))
    return True


class FlowTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.benches = production("Items.xml")
        cls.crate = cls.benches.pop("tsm_metalcrate")
        cls.room = production("Map/RoomItems.xml")
        cls.cost = {k: n for line in load(ROOT, "industry") for k, n in line["products"].items()}

    def test_last_batch_in_either_order(self):
        self.assertEqual(self.benches.keys(), load(ROOT, "production_index")["recipes"].keys())
        self.assertEqual(self.room.keys(), self.benches.keys())
        for a, b in product(self.benches, repeat=2):
            # Share the last available quantity of every common input.
            left, right = inputs(self.benches[a]), inputs(self.benches[b])
            shared = left.keys() & right.keys()
            if not shared:
                continue
            start = {k: max(left.get(k, 0), right.get(k, 0)) for k in left.keys() | right.keys()}
            for first, second in ((self.benches, self.room), (self.room, self.benches)):
                stock = start.copy()
                self.assertTrue(settle(first[a], stock))
                self.assertFalse(settle(second[b], stock))
                expected = {k: v - left.get(k, 0) for k, v in start.items()}
                expected[a] = expected.get(a, 0) + int(first[a].find("ProducedItem").get("Amount"))
                self.assertEqual(stock, expected)

    def test_stock_pause_without_starvation_and_restock(self):
        for key, spec in load(ROOT, "production_index")["recipes"].items():
            batch, limit = spec["amount"], spec["cap"]
            for existing in (limit - batch + 1, limit, limit + 1):
                stock = dict(spec["inputs"], **{key: existing})
                original = stock.copy()
                self.assertFalse(settle(self.room[key], stock))
                self.assertEqual(stock, original)
                stock[key] = limit - batch
                self.assertTrue(settle(self.benches[key], stock))
                self.assertEqual(stock[key], limit)
                self.assertFalse(any(stock[k] for k in spec["inputs"]))

    def test_every_project_short_one(self):
        for route in (self.benches, self.room):
            for recipe in route.values():
                for component in inputs(recipe):
                    stock = inputs(recipe)
                    stock[component] -= 1
                    original = stock.copy()
                    self.assertFalse(settle(recipe, stock))
                    self.assertEqual(stock, original)

    def test_first_batch_and_stack_boundaries(self):
        self.assertEqual(sum(self.cost.values()), 828)
        self.assertEqual((min(self.cost.values()), max(self.cost.values())), (1, 20))
        self.assertEqual(self.cost["tsm_weaponbackpack_new"], 3)
        for route in ("Items.xml", "Map/RoomItems.xml"):
            xml = ET.parse(ROOT / "package" / route)
            supply = [r for r in xml.iter("ConvertItem") if r.find("ProducedItem").get("item") == LOT]
            sizes = [int(r.find("ProducedItem").get("Amount")) for r in supply]
            self.assertEqual(sizes, [1] if route == "Items.xml" else [1, 4])
            for count, recipe in zip(sizes, supply):
                self.assertEqual({n.get("item"): int(n.get("amount")) for n in recipe.findall("ConsumedItem")},
                                 {"steel": 2 * count, "plastic": count})

    def test_empty_crate_debit_cap_and_restock(self):
        stock = {LOT: 1}
        self.assertFalse(settle(self.crate, stock))
        stock[LOT] += 3
        self.assertTrue(settle(self.crate, stock))
        self.assertFalse(settle(self.crate, stock))
        self.assertEqual(stock, {LOT: 2, "tsm_metalcrate": 1})
        del stock["tsm_metalcrate"]
        self.assertTrue(settle(self.crate, stock))
        self.assertEqual(stock, {LOT: 0, "tsm_metalcrate": 1})

    def test_public_guide_includes_no_local_labels(self):
        page = render()
        self.assertIn('"names":{}', page)
        self.assertNotIn(str(ROOT), page)
        for item in self.cost:
            self.assertIn(item, page)


class PeerTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.pack = ROOT / "package"
        root = Path(temp.name)
        self.peer = copytree(self.pack, root / "copy")
        self.archive = root / "peer.zip"
        with ZipFile(self.archive, "w") as target:
            for path in self.pack.rglob("*"):
                if path.is_file():
                    target.write(path, PREFIX + path.relative_to(self.pack).as_posix())

    def test_same_content_different_line_endings(self):
        path = self.peer / "Items.xml"
        path.write_bytes(path.read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"))
        self.assertIn("14 files match", check(self.archive, self.pack, self.peer))

    def test_divergent_client(self):
        path = self.peer / "Technologies.xml"
        path.write_bytes(path.read_bytes().replace(b'cost="4"', b'cost="1"'))
        with self.assertRaisesRegex(ValueError, "client B: Technologies.xml"):
            check(self.archive, self.pack, self.peer)

    def test_wrong_room(self):
        path = next(self.peer.rglob("*.sub"))
        path.write_bytes(path.read_bytes()[:-1])
        with self.assertRaisesRegex(ValueError, "server: Map/"):
            check(self.peer, self.pack, self.archive)

    def test_leftover_old_file(self):
        (self.peer / "Extra.xml").touch()
        with self.assertRaisesRegex(ValueError, "client A: .*1 extra"):
            check(self.archive, self.peer, self.pack)
