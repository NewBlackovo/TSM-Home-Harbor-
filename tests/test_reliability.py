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


def settle(recipe, stock):
    """Sequential reference only. Independent of DLC implementation."""
    required = recipe.find("Requirement")
    consumed = recipe.find("ConsumedItem")
    output = recipe.find("ProducedItem")
    key, amount = consumed.get("item"), int(consumed.get("amount"))
    if required.get("condition") != "eq 0" or stock.get(required.get("item"), 0) != 0 or stock[key] < amount:
        return False
    stock[key] -= amount
    stock[output.get("item")] = int(output.get("Amount"))
    return True


class FlowTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.benches = production("Items.xml")
        cls.crate = cls.benches.pop("tsm_metalcrate")
        cls.room = production("Map/RoomItems.xml")
        cls.cost = {k: n for line in load(ROOT, "industry") for k, n in line["products"].items()}

    def test_last_batch_in_either_order(self):
        self.assertEqual(self.benches.keys(), self.cost.keys())
        self.assertEqual(self.room.keys(), self.cost.keys())
        for a, b in product(self.cost, repeat=2):
            start = max(self.cost[a], self.cost[b])
            for first, second in ((self.benches, self.room), (self.room, self.benches)):
                stock = {LOT: start}
                self.assertTrue(settle(first[a], stock))
                self.assertFalse(settle(second[b], stock))
                self.assertEqual(stock, {LOT: start - self.cost[a], a: 1})

    def test_stock_pause_without_starvation_and_restock(self):
        for key, price in self.cost.items():
            for existing in (1, 2):
                stock = {LOT: price, key: existing}
                self.assertFalse(settle(self.room[key], stock))
                self.assertEqual(stock, {LOT: price, key: existing})
                del stock[key]
                self.assertTrue(settle(self.benches[key], stock))
                self.assertEqual(stock, {LOT: 0, key: 1})

    def test_every_project_short_one(self):
        for route in (self.benches, self.room):
            for key, price in self.cost.items():
                stock = {LOT: price - 1}
                self.assertFalse(settle(route[key], stock))
                self.assertEqual(stock, {LOT: price - 1})

    def test_first_batch_and_stack_boundaries(self):
        self.assertEqual(sum(self.cost.values()), 873)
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
