import csv
import io
import re
import unittest
from xml.etree import ElementTree as ET

from tools.art import SHEETS, inventory
from tools.duties import roster
from tools.model import ROOT, load


class Operations(unittest.TestCase):
    def test_workstations_and_portable_variants(self):
        lines = load(ROOT, "production_index")["lines"]
        roles = roster(ROOT, lines)
        items = {i.get("identifier"): i.find("WorkstationComponent")
                 for source in ("Items.xml", "Map/RoomItems.xml")
                 for i in ET.parse(ROOT / "package" / source).getroot()}
        cn, en = (ET.parse(ROOT / "package" / "Texts" / (name + ".xml"))
                  for name in ("SimplifiedChinese", "English"))
        self.assertEqual(36, len(roles))
        for key, (attrs, zh, english) in roles.items():
            names = [key + "_bench", key + "_insert"]
            if key in {"electronics", "armament"}:
                names.append("depot_" + key)
            for name in names:
                with self.subTest(workstation=name):
                    job = items["tsmhh_" + name]
                    self.assertEqual("1", job.get("MaxAssignedNPCs"))
                    self.assertEqual(attrs, {a: job.get(a) for a in attrs})
                    self.assertIn(zh + "岗", cn.findtext("entitydescription.tsmhh_" + name))
                    self.assertIn(english + " duty", en.findtext("entitydescription.tsmhh_" + name))
        for name in ("tsmhh_packingbench", "tsmhh_room_receiving"):
            self.assertEqual("75", items[name].get("SkillIncreasePerWorldStep"))

    def test_transport_is_limited_to_parts_and_lots(self):
        src = (ROOT / "package/CSharp/Shared/Freight.cs").read_text(encoding="utf-8")
        cargo = {key: (int(cap), tech) for key, cap, tech in
                 re.findall(r'\["(\w+)"\] = \((\d+), "(\w+)"\)', src)}
        parts = {k[6:]: (v["cap"], v["line"]) for k, v in load(ROOT, "production_index")["recipes"].items()
                 if v["kind"] == "part"}
        self.assertEqual(cargo, dict(parts, supplylot=(16, "cargo")))

    def test_guard_coverage(self):
        keys = (ROOT / "package/CSharp/Shared/DutyKeys.cs").read_text(encoding="utf-8")
        self.assertEqual({f"tsmhh_{line}_{variant}" for line in load(ROOT, "duties")["securityofficer"]["lines"]
                          for variant in ("bench", "insert")}, set(re.findall(r'"(tsmhh_\w+)"', keys)))

    def test_artwork_coverage(self):
        rows = list(csv.reader(io.StringIO(inventory().decode("utf-8-sig"))))[1:]
        self.assertEqual(102, len(rows))
        self.assertEqual(92, len({row[9] for row in rows}))
        self.assertEqual(39, len({(row[0], *row[4:8]) for row in rows}))
        self.assertEqual(set(SHEETS), {row[0] for row in rows})
