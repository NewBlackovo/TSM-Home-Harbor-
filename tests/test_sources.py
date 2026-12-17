"""Small synthetic inputs, no workshop content required."""
import tempfile
import unittest
from pathlib import Path
from xml.etree import ElementTree as ET

from tools.check_install import check_source, check_talents, definitions, reference_files


class SourceTests(unittest.TestCase):
    def test_nonstandard_item_and_override(self):
        source = ET.fromstring('<Items><Override><Kit identifier="test"><RequiredItem identifier="not_a_prefab"/></Kit></Override></Items>')
        self.assertEqual([n.get("identifier") for n in definitions(source)], ["test"])

    def test_access_rules_are_case_insensitive(self):
        for text in ('<Item HideInMenus="TRUE"/>', '<Item><Price MinLevelDifficulty="2"/></Item>',
                     '<Item><RequiredReputation/></Item>', '<Item><Price MinReputation="1"/></Item>'):
            with self.subTest(text=text), self.assertRaises(ValueError):
                check_source(ET.fromstring(text), "test")

    def test_no_talent_bypass(self):
        manifest = ET.fromstring('<Pack><Talents file="%ModDir%/talents.xml"/></Pack>')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "talents.xml").write_text(
                '<Talents><Talent><AddedRecipe ItemIdentifier="TSM_Test"/></Talent></Talents>',
                encoding="utf-8")
            check_talents(root, manifest, {"tsm_other"})
            with self.assertRaisesRegex(ValueError, "Talent recipe"):
                check_talents(root, manifest, {"tsm_test"})

    def test_reference_is_not_install_manifest(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Items").mkdir()
            (root / "Items" / "bench.xml").touch()
            (root / "other.xml").touch()
            reference = reference_files(root)
            self.assertEqual(reference.tag, "Reference")
            self.assertEqual([entry.get("file") for entry in reference], ["%ModDir%/Items/bench.xml"])
