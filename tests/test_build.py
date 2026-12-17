import shutil
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from tools.build import FILES, ROOT, build, check_docs, validate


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
        for folder in ("tools", "tests", ".github"):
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

    def test_no_recipe_lock(self):
        self.reject_change("Items.xml", "</Items>", "<TechnologyRecipeUnlock /></Items>", "Forbidden")

    def test_no_override(self):
        self.reject_change("Items.xml", "</Items>", "<Override /></Items>", "Forbidden")

    def test_research_gate(self):
        self.reject_change("Items.xml", "engineering", "powergrid", "Research gate")

    def test_no_unpaid_batches(self):
        self.reject_change("Items.xml", 'amount="2"', 'amount="0"', "Invalid batch")

    def test_output_id(self):
        self.reject_change("Items.xml", "tsm_metalcrate", "other", "Invalid batch")

    def test_localization(self):
        self.reject_change("Texts/English.xml", "TSM Packing Bench", "", "English")

    def test_package_boundary(self):
        (self.package / "foreign.xml").touch()
        with self.assertRaisesRegex(ValueError, "inventory"):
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
                             ["TSMHomeHarbor/" + n for n in sorted([*FILES, "filelist.xml"])])
            self.assertIsNone(archive.testzip())
            for path in archive.namelist():
                source = self.package / path.split("/", 1)[1]
                self.assertEqual(archive.read(path), source.read_bytes().replace(b"\r\n", b"\n"))
