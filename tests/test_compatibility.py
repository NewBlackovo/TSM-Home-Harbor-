"""HH-14. Only published IDs and synthetic saves here. No game or workshop files needed."""
import gzip
import json
import struct
import tempfile
import unittest
from copy import deepcopy
from pathlib import Path
from zipfile import ZipFile

from tools.check_upgrade import audit_save, review_switches, session_xml, stage, verify_package
from tools.compatibility import (ROOT, baseline, check_compatibility, compare, package_digest,
                                 retirement_plan)


def entry(name, contents):
    encoded = name.encode("utf-16-le")
    return struct.pack("<I", len(encoded) // 2) + encoded + struct.pack("<I", len(contents)) + contents


class CompatibilityTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.directory = Path(self.tmp.name)
        self.old = baseline()
        self.new = deepcopy(self.old)
        self.new["version"] = "0.5.0"

    def test_reviewed_identifiers_and_switches(self):
        self.assertEqual(len(self.old["ids"]["items"]), 72)
        self.assertEqual(len(self.old["ids"]["technologies"]), 33)
        self.assertEqual(set(self.old["native"]), set(self.old["recipes"]))
        self.assertEqual(len(set(self.old["native"].values())), 181)
        self.assertEqual(self.old["native"]["tsm_weaponbackpack_new"], 2539513677)

    def test_current_contract(self):
        result = check_compatibility(ROOT / "package")
        self.assertTrue(result["requires_fresh_save"])
        self.assertEqual(result["retired"], retirement_plan(ROOT))
        self.assertFalse(result["retired"].keys() & set(result["changed_recipes"]))

    def test_pinned_baseline_rejects_silent_regeneration(self):
        data = self.directory / "data"
        data.mkdir()
        (data / "compatibility_040.json").write_text("{}", encoding="utf8")
        with self.assertRaisesRegex(ValueError, "baseline"):
            baseline(self.directory)

    def test_breaking_identity_requires_migration(self):
        for identity in ("technologies", "events", "states", "items"):
            candidate = deepcopy(self.new)
            candidate["ids"][identity].pop()
            with self.subTest(group=identity), self.assertRaisesRegex(ValueError, "Migration"):
                compare(self.old, candidate)
        for key in ("room:35", "gate:tsmhh_armor_insert", "state:tsmhh_reserve_state"):
            candidate = deepcopy(self.new)
            candidate["bindings"].pop(key)
            with self.subTest(binding=key), self.assertRaisesRegex(ValueError, "Migration"):
                compare(self.old, candidate)

    def test_version_reuse_and_unsafe_save_policy(self):
        candidate = dict(self.old, digest="another package")
        with self.assertRaisesRegex(ValueError, "version"):
            compare(self.old, candidate)
        with self.assertRaisesRegex(ValueError, "Downgrade"):
            compare(self.old, dict(self.new, version="0.3.9"))
        self.new["fresh"] = False
        with self.assertRaisesRegex(ValueError, "save policy"):
            compare(self.old, self.new)

    def test_retirement_is_explicit_and_cannot_cover_nonproducts(self):
        product = "tsm_pps43"
        with self.assertRaisesRegex(ValueError, "retirement"):
            compare(self.old, self.new, {product: "Retained in error"})
        self.new["recipes"].pop(product)
        for entries in self.new["stations"].values():
            if product in entries:
                entries.remove(product)
        with self.assertRaisesRegex(ValueError, "retirement"):
            compare(self.old, self.new)
        self.assertIn(product, compare(self.old, self.new, {product: "Original channels only"})["retired"])
        with self.assertRaisesRegex(ValueError, "approved"):
            compare(self.old, self.new, {"tsmhh_supplylot": "Invalid"})

    def test_moving_conversions_is_detected(self):
        self.new["stations"]["tsmhh_outfit_bench"].remove("tsm_weaponbackpack_new")
        with self.assertRaisesRegex(ValueError, "moved"):
            compare(self.old, self.new)

    def test_empty_retirement_reason(self):
        data = self.directory / "data"
        data.mkdir()
        (data / "retired.json").write_text('{"schema":1,"products":{"tsm_pps43":" "}}', encoding="utf8")
        with self.assertRaisesRegex(ValueError, "reason"):
            retirement_plan(self.directory)

    def test_save_audit_maps_exact_switch_and_omits_sensitive_fields(self):
        raw = b"""<Gamesession selectedcontentpackagenames="Vanilla|T.S.M. Home &amp; Harbor" mapseed="private-seed">
          <Research prefab="tsmhh_outfit" isfinished="true"/>
          <Data key="tsmhh_reserve_state" value="3"/>
          <ResourceGenerator ItemPrefabIdentifier="tsmhh_outfit_bench" EnabledConversions="2539513677"/>
          <ResourceGenerator ItemPrefabIdentifier="tsmhh_armor_insert" DisabledConversions="121192669"/>
          <ResourceGenerator ItemPrefabIdentifier="tsmhh_packingbench" EnabledConversions="2539513677"/>
        </Gamesession>"""
        save = self.directory / "archive.save"
        data = gzip.compress(entry("测试艇.sub", b"fake") + entry("gamesession.xml", raw))
        save.write_bytes(data)
        changes = {"changed_recipes": ["tsm_general_vest"], "retired": {}}
        result = audit_save(session_xml(save), self.old, changes)
        self.assertEqual(result["completed"], ["tsmhh_outfit"])
        self.assertEqual(result["states"]["tsmhh_reserve_state"], 3)
        self.assertEqual([x["action"] for x in result["switches"]], ["unchanged", "review"])
        self.assertEqual([x["enabled"] for x in result["switches"]], [True, False])
        self.assertEqual(result["unknown"], 1)
        self.assertNotIn("private-seed", json.dumps(result))
        self.assertEqual(save.read_bytes(), data)

    def test_retired_switch_cannot_be_reused(self):
        station = next(k for k, v in self.old["stations"].items() if "tsm_m3" in v)
        token = self.old["native"]["tsm_m3"]
        raw = (f'<Gamesession selectedcontentpackagenames="T.S.M. Home &amp; Harbor">'
               f'<ResourceGenerator ItemPrefabIdentifier="{station}" EnabledConversions="{token}"/>'
               '</Gamesession>').encode()
        changes = {"changed_recipes": [], "retired": retirement_plan(ROOT)}
        info = audit_save(raw, self.old, changes)
        self.assertEqual(info["switches"][0]["action"], "retired")

    def test_review_uses_current_recipe_not_the_old_switch_hash(self):
        choices = [{"product": "kept", "action": "review"}, {"product": "gone", "action": "retired"}]
        recipe = {"inputs": {"part": 2, "lots": 1}, "amount": 2, "cap": 4}
        review_switches(choices, {"schema": 1, "recipes": {"kept": recipe}})
        self.assertEqual(choices[0]["target"], recipe)
        self.assertNotIn("target", choices[1])
        with self.assertRaisesRegex(ValueError, "schema"):
            review_switches(choices, {"schema": 99})

    def test_archive_boundaries(self):
        save = self.directory / "bad.save"
        item = entry("gamesession.xml", b"not a session")
        for value in (item[:-2], item * 2, entry("other.xml", b"no"), struct.pack("<I", 2**32 - 1)):
            save.write_bytes(gzip.compress(value))
            with self.assertRaises(ValueError):
                session_xml(save)
        with self.assertRaisesRegex(ValueError, "campaign"):
            audit_save(b"<Gamesession/>", self.old, {})

    def test_package_path_and_inventory_integrity(self):
        path = self.directory / "old.zip"
        for key in ("other/filelist.xml", "TSMHomeHarbor/../filelist.xml", "TSMHomeHarbor/filelist.xml"):
            with ZipFile(path, "w") as z:
                z.writestr(key, b"not the old package")
            with self.assertRaises(ValueError):
                verify_package(path, self.old)

    def test_staging_creates_rollback_and_never_overwrites(self):
        folder = self.directory / "next"
        package = self.directory / "package"
        package.mkdir()
        (package / "filelist.xml").write_bytes(b"new")
        previous = {"filelist.xml": b"old\n"}
        save = self.directory / "test.save"
        save.write_bytes(b"old campaign")
        sidecar = self.directory / "test_CharacterData.xml"
        sidecar.write_bytes(b"crew")
        stage(folder, previous, package, {"requires_fresh_save": True}, save)
        self.assertEqual((folder / "candidate/TSMHomeHarbor/filelist.xml").read_bytes(), b"new")
        old = folder / "rollback/TSMHomeHarbor"
        self.assertEqual(verify_package(old, {"digest": package_digest(previous)}), previous)
        for path in save, sidecar:
            self.assertEqual(path.read_bytes(), (folder / "rollback/campaign" / path.name).read_bytes())
        self.assertFalse(list((folder / "candidate").rglob("*.save")))
        with self.assertRaisesRegex(ValueError, "new directory"):
            stage(folder, previous, package, {}, save)
