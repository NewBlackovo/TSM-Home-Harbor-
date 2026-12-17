import gzip
import shutil
import tempfile
import unittest
from pathlib import Path
from xml.etree import ElementTree as ET

from tools.adapt_room import adapt
from tools.build import ROOT, validate
from tools.room import ROOM_PATH


class RoomTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.package = Path(temp.name) / "package"
        shutil.copytree(ROOT / "package", self.package)
        shutil.copytree(ROOT / "data", self.package.parent / "data")
        self.path = self.package / ROOM_PATH
        self.room = ET.fromstring(gzip.decompress(self.path.read_bytes()))

    def reject(self, message):
        self.path.write_bytes(gzip.compress(ET.tostring(self.room, encoding="utf-8")))
        with self.assertRaisesRegex(ValueError, message):
            validate(self.package)

    def change_xml(self, file, path, attribute, value, message):
        xml = self.package / "Map" / file
        tree = ET.parse(xml)
        tree.find(path).set(attribute, value)
        tree.write(xml, encoding="utf-8")
        with self.assertRaisesRegex(ValueError, message):
            validate(self.package)

    def test_originals_are_pinned(self):
        with self.assertRaisesRegex(ValueError, "Source changed"):
            adapt(self.path, self.path)

    def test_truncated_room(self):
        self.path.write_bytes(self.path.read_bytes()[:-8])
        with self.assertRaisesRegex(ValueError, "compressed module"):
            validate(self.package)

    def test_missing_hull(self):
        self.room.remove(self.room.find("Hull"))
        self.reject("Room inventory")

    def test_geometry(self):
        self.room.find("Structure").set("rect", "0,0,2,2")
        self.reject("Original structure")

    def test_path_between_doors(self):
        self.room.find("WayPoint[@ID='91']").set("linkedto1", "96")
        self.reject("Broken path")

    def test_research_seat_requires_native_name_attribute(self):
        self.room.find("Item[@ID='105']").attrib.pop("name")
        self.reject("Missing native item name")

    def test_right_waypoint_center_outside_hull(self):
        self.room.find("WayPoint[@ID='97']").set("x", "344")
        self.reject("Broken path")

    def test_door_waypoint_no_longer_inside_gap(self):
        self.room.find("WayPoint[@ID='86']").set("x", "-696")
        self.reject("Broken path")

    def test_power_endpoints(self):
        port = self.room.find("Item[@ID='101']/ConnectionPanel/input")
        port.remove(port.find("link"))
        self.reject("power connections")

    def test_stray_wire_inflates_bounds(self):
        self.room.find("Item[@ID='81']").set("rect", "-453,-720,42,16")
        self.reject("outside room")

    def test_legacy_slot(self):
        self.room.find("Item[@ID='36']").set("identifier", "tsmhh_workstation_slot")
        self.reject("Unbound")

    def test_swap_center_must_be_integral(self):
        self.room.find("Item[@ID='36']").set("rect", "-192,104,87,187")
        self.reject("Half-pixel swap center")

    def test_swap_center_must_match_insert(self):
        self.change_xml("RoomItems.xml", ".//SwappableItem[@replacementonuninstall]",
                        "origin", "87.5,187", "Inconsistent swap geometry")

    def test_swap_size_must_match_slot(self):
        self.change_xml("RoomItems.xml", "Item[@identifier='tsmhh_room_slot']/Sprite",
                        "sourcerect", "1,1,175,374", "Inconsistent swap geometry")

    def test_no_manual_link(self):
        self.room.find("Item[@ID='71']").set("linked", "44,35")
        self.reject("Room links")

    def test_no_initial_stock(self):
        self.room.find("Item[@ID='35']/ItemContainer").set("contained", "43")
        self.reject("initial stock")

    def test_no_autofill(self):
        self.room.find("Item[@ID='35']/ItemContainer").set("AutoFill", "True")
        self.reject("initial stock")

    def test_fixed_storage(self):
        self.room.find("Item[@ID='35']").set("AllowSwapping", "True")
        self.reject("room equipment")

    def test_no_advanced_bypass(self):
        self.change_xml("RoomItems.xml", ".//ResourceGenerator[@unlockresearchtiers]",
                        "unlockresearchtiers", "basic,advanced", "research tier")

    def test_module_gate(self):
        self.change_xml("Modules.xml", ".//RequiredResearch", "identifier", "tsmhh_res_adv", "construction gate")

    def test_swap_gate(self):
        self.change_xml("SwappableInfos.xml", "OutpostSwappableInfo", "RequiredTechnology",
                        "engineering", "swap gate")

    def test_restore_empty_slot(self):
        self.change_xml("RoomItems.xml", ".//SwappableItem[@replacementonuninstall]",
                        "replacementonuninstall", "other", "Unsafe uninstall")

    def test_catalog_and_room_projects_cannot_diverge(self):
        self.change_xml("RoomItems.xml", ".//Requirement", "condition", "lte 1", "recipe drift")
