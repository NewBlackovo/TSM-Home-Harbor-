import shutil
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from tools.room import ROOM_FILES
from tools.build import FILES, SCRIPTS, ROOT, build, check_docs, validate


class BuildTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.package = self.root / "package"
        shutil.copytree(ROOT / "package", self.package)
        shutil.copytree(ROOT / "docs", self.root / "docs")
        for page in ROOT.glob("*.md"):
            shutil.copy(page, self.root)
        # Mirror local link targets without including them in the install archive.
        for folder in ("tools", "tests", ".github", "data"):
            shutil.copytree(ROOT / folder, self.root / folder)

    def reject_change(self, file, before, after, error):
        path = self.package / file
        content = path.read_text(encoding="utf-8")
        self.assertIn(before, content)
        path.write_text(content.replace(before, after, 1), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, error):
            validate(self.package)

    def test_both_dependencies_required(self):
        self.reject_change("filelist.xml", 'operator="And"', 'operator="Or"', "AND gate")

    def test_dlc_registration_order(self):
        self.reject_change("filelist.xml", 'order="Above"', 'order="Below"', "Dependency mismatch")

    def test_commission_drift(self):
        self.reject_change("Dispatch.xml", 'amount="320"', 'amount="321"', "Stale generated")

    def test_container_cannot_be_dispatched(self):
        self.reject_change("Items.xml", '<Body width="40" height="27"', '<ItemContainer/><Body width="40" height="27"',
                           "Unsafe order cargo")

    def test_no_recipe_lock(self):
        self.reject_change("Items.xml", "</Items>", "<TechnologyRecipeUnlock /></Items>", "Forbidden")

    def test_no_override(self):
        self.reject_change("Items.xml", "</Items>", "<Override /></Items>", "Forbidden")

    def test_research_gate(self):
        self.reject_change("Items.xml", "engineering", "powergrid", "Research gate")

    def test_no_unpaid_batches(self):
        self.reject_change("Items.xml", 'item="steel" amount="2"', 'item="steel" amount="0"', "Invalid batch")

    def test_output_id(self):
        self.reject_change("Items.xml", "tsm_metalcrate", "other", "Invalid batch")

    def test_localization(self):
        self.reject_change("Texts/English.xml", "Supply bench", "", "English")

    def test_package_boundary(self):
        (self.package / "foreign.xml").touch()
        with self.assertRaisesRegex(ValueError, "inventory"):
            build(self.root)

    def test_new_recipe_lock_not_in_manifest(self):
        self.reject_change("filelist.xml", "<Technology ", "<TechnologyRecipeUnlock ", "Forbidden")

    def test_incorrect_cap(self):
        self.reject_change("Items.xml", 'condition="eq 0"', 'condition="lt 1"', "stock limit")

    def test_template_drift(self):
        self.reject_change("Items.xml", 'cost="850"', 'cost="1"', "Stale generated")

    def test_tier_mismatch(self):
        self.reject_change("TechnologyTree.xml", 'identifier="advanced"', 'identifier="alien"', "layout")

    def test_unlock_binding(self):
        self.reject_change("Technologies.xml", 'entityname.tsmhh_outfit_bench', 'entityname.other', "Unlock")

    def test_new_station_research_gate(self):
        self.reject_change("Items.xml", 'identifier="tsmhh_armor"', 'identifier="engineering"', "gate")

    def test_industry_table(self):
        path = self.root / "docs/INDUSTRY.md"
        path.write_text(path.read_text(encoding="utf-8").replace("850 / 3 / 1", "0 / 0 / 0"), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "summary"):
            build(self.root)

    def test_docs_version(self):
        with self.assertRaisesRegex(ValueError, "version"):
            check_docs(self.root, "99.99.99")

    def test_docs_links(self):
        with (self.root / "HANDOFF.md").open("a", encoding="utf-8") as page:
            page.write("[missing](docs/missing.md)")
        with self.assertRaisesRegex(ValueError, "broken link"):
            build(self.root)

    def test_zip(self):
        output = build(self.root)
        original = output.read_bytes()
        self.assertEqual(original, build(self.root).read_bytes())
        with ZipFile(output) as archive:
            self.assertEqual(archive.namelist(),
                             ["TSMHomeHarbor/" + n for n in sorted([*FILES, "filelist.xml", *ROOM_FILES, *SCRIPTS])])
            self.assertIsNone(archive.testzip())
            for path in archive.namelist():
                source = self.package / path.split("/", 1)[1]
                raw = source.read_bytes()
                self.assertEqual(archive.read(path), raw if path.endswith(".sub") else raw.replace(b"\r\n", b"\n"))
