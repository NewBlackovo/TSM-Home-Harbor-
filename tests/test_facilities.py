"""HH-17 to HH-19. Construction, permanent equipment and storage boundaries."""
import gzip
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from xml.etree import ElementTree as ET

from tools.build import ROOT, validate
from tools.depot import DEPOT_PATH, DEPOT_SLOT, DEPOT_SWAP, storage_groups
from tools.facilities import read_modules
from tools.generate import generate_all
from tools.guide import render
from tools.model import LOT, load
from tools.room import ROOM_PATH


class FacilityTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.package = self.root / "package"
        for name in ("package", "data", "docs"):
            shutil.copytree(ROOT / name, self.root / name)

    def change(self, path, selector, attr, value, expected):
        file = self.package / path
        binary = file.suffix == ".sub"
        raw = file.read_bytes()
        root = ET.fromstring(gzip.decompress(raw) if binary else raw)
        node = root.find(selector) if selector else root
        node.set(attr, value)
        raw = ET.tostring(root, encoding="utf-8")
        file.write_bytes(gzip.compress(raw) if binary else raw)
        with self.assertRaisesRegex(ValueError, expected):
            validate(self.package)

    def test_repeatable_from_manufacturing_shell(self):
        original = (self.package / ROOM_PATH).read_bytes()
        path = self.package / DEPOT_PATH
        expected = gzip.decompress(path.read_bytes())
        path.unlink()
        generate_all(self.root)
        self.assertEqual(gzip.decompress(path.read_bytes()), expected)
        self.assertEqual(original, (self.package / ROOM_PATH).read_bytes())
        validate(self.package)

    def test_registration_required_for_return_visit(self):
        self.change("filelist.xml", ".//OutpostModule", "file", "%ModDir%/" + DEPOT_PATH, "registration")

    def test_saved_name_must_resolve(self):
        self.change(DEPOT_PATH, None, "name", "TSMHH_ManufacturingRoom", "Saved module name")

    def test_no_free_depot(self):
        path = self.root / "data/facilities.json"
        data = load(self.root, "facilities")
        for field, invalid in (("price", 0), ("duration", -1), ("limit", True)):
            bad = json.loads(json.dumps(data))
            bad["modules"]["depot"][field] = invalid
            path.write_text(json.dumps(bad), encoding="utf8")
            with self.assertRaisesRegex(ValueError, "terms"):
                read_modules(self.root)

    def test_no_module_file_alias(self):
        path = self.root / "data/facilities.json"
        data = load(self.root, "facilities")
        data["modules"]["depot"]["file"] = ROOM_PATH
        path.write_text(json.dumps(data), encoding="utf8")
        with self.assertRaisesRegex(ValueError, "module path"):
            read_modules(self.root)

    def test_cost_follows_source_to_native_and_guide(self):
        config = self.root / "data/facilities.json"
        data = load(self.root, "facilities")
        data["modules"]["depot"].update(price=3897, duration=4)
        config.write_text(json.dumps(data), encoding="utf8")
        generate_all(self.root)
        validate(self.package)
        native = ET.parse(self.package / "Map/Modules.xml").find("*[@identifier='tsmhh_depot_module']")
        self.assertEqual((native.get("price"), native.get("TimeStepsToBuild")), ("3897", "4"))
        self.assertIn('"price":3897', render(self.root))

    def test_research_blocks_early_access_to_fixed_bench(self):
        self.change("Map/Modules.xml", "*[@identifier='tsmhh_depot_module']/RequiredResearch",
                    "identifier", "engineering", "construction gate")

    def test_separate_category_caps(self):
        nodes = list(ET.parse(self.package / "Map/Modules.xml").getroot())
        self.assertEqual(len({n.get("category") for n in nodes}), 2)
        self.assertTrue(all(n.get("MaxCountPerCategory") == "1" for n in nodes))

    def test_only_two_processing_options(self):
        prefabs = ET.parse(self.package / "Map/RoomItems.xml")
        family = {n.get("identifier") for n in prefabs.getroot()
                  if n.find(f"SwappableItem[@swapidentifier='{DEPOT_SWAP}']") is not None}
        self.assertEqual(family, {DEPOT_SLOT, "tsmhh_depot_electronics", "tsmhh_depot_armament"})

    def test_empty_bay_cannot_accept_regular_inserts(self):
        self.change("Map/RoomItems.xml", f"*[@identifier='{DEPOT_SLOT}']/SwappableItem",
                    "swapidentifier", "tsmhh_room_swap", "empty bay")

    def test_depot_equipment_not_removable(self):
        self.change(DEPOT_PATH, "Item[@ID='71']", "AllowSwapping", "True", "depot equipment")

    def test_missing_depot_power_return(self):
        self.change(DEPOT_PATH, "Item[@ID='46']/ConnectionPanel/*/link", "w", "83", "power connections")

    def test_no_free_stock(self):
        self.change(DEPOT_PATH, "Item[@ID='44']/ItemContainer", "contained", "43", "initial stock")

    def test_depot_locker_cannot_swap(self):
        self.change(DEPOT_PATH, "Item[@ID='35']", "AllowSwapping", "True", "depot equipment")

    def test_wrong_storage_placement(self):
        self.change(DEPOT_PATH, "Item[@ID='72']", "rect", "-39,104,87,187", "footprint")

    def test_no_storage_tags_or_wrong_outputs(self):
        self.change("Map/RoomItems.xml", "*[@identifier='tsmhh_depot_ammo']/ItemContainer/Containable",
                    "items", "weapon,tsm_weaponbackpack_new", "storage rules")

    def test_partition_and_sample_destinations(self):
        plan = load(self.root, "production_index")
        groups = storage_groups(plan["lines"], plan["recipes"])
        self.assertEqual([len(groups[k]) for k in ("parts", "ammo", "gear")], [9, 74, 90])
        self.assertIn(LOT, groups["parts"])
        self.assertIn("tsmhh_laminate", groups["parts"])
        self.assertIn("tsm_kep_spear", groups["ammo"])
        self.assertIn("tsm_kep", groups["gear"])
        self.assertIn("tsm_general_vest", groups["gear"])
        self.assertNotIn("tsm_pps43", groups["gear"])

    def test_repeated_item_in_production_rejected(self):
        plan = load(self.root, "production_index")
        plan["lines"][1]["products"]["tsm_weaponbackpack_new"] = 3
        with self.assertRaisesRegex(ValueError, "partition"):
            storage_groups(plan["lines"], plan["recipes"])
