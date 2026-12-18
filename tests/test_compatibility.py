"""HH-14. Only published IDs and synthetic saves here. No game or workshop files needed."""
import gzip
import json
import struct
import tempfile
import unittest
from copy import deepcopy
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

from tools.check_upgrade import (audit_save, check_upgrade, review_switches, select_source,
                                 session_xml, stage, verify_package)
from tools.compatibility import (BASE, LATEST, ROOT, baseline, check_compatibility, compare,
                                 current_snapshot, package_digest, retirement_plan, snapshot)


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
        result = check_compatibility(ROOT / "package", BASE)
        self.assertTrue(result["requires_fresh_save"])
        self.assertEqual(result["retired"], retirement_plan(ROOT))
        self.assertFalse(result["retired"].keys() & set(result["changed_recipes"]))
        recent = check_compatibility(ROOT / "package")
        self.assertEqual(recent["from"], LATEST)
        self.assertEqual(recent["retired"], {})
        self.assertEqual(recent["changed_recipes"], [])
        self.assertEqual(recent["changed_research"], [])
        self.assertEqual(recent["added_modules"], {})
        depot = check_compatibility(ROOT / "package", "0.5.0")["added_modules"]["tsmhh_depot_module"]
        self.assertEqual(depot["research"], ["tsmhh_forming"])
        self.assertEqual(list(depot["anchors"].values()).count("tsmhh_depot_slot"), 2)

    def test_release_delta_restores_native_hashes_without_mutating_prior_snapshot(self):
        recent = baseline(version="0.5.0")
        self.assertEqual(len(recent["ids"]["items"]), 86)
        self.assertEqual(len(recent["ids"]["technologies"]), 36)
        self.assertEqual(len(set(recent["native"].values())), 175)
        self.assertEqual(recent["native"]["tsm_general_vest"], 825370448)
        self.assertEqual(recent["native"]["tsmhh_blank"], 2587421286)
        self.assertEqual(recent["native"]["tsm_weaponbackpack_new"], 2539513677)
        self.assertEqual(recent["bindings"]["module:tsmhh_manufacturing_module"]["research"], ["engineering"])
        self.assertNotIn("tsm_m3", recent["recipes"])
        changes = compare(self.old, recent, retirement_plan(ROOT))
        self.assertEqual((len(changes["changed_recipes"]), len(changes["changed_research"])), (161, 28))
        self.assertEqual(baseline(), self.old)

    def test_both_module_anchors_are_local_and_protected(self):
        package = ROOT / "package"
        files = {p.relative_to(package).as_posix(): p.read_bytes() for p in package.rglob("*") if p.is_file()}
        self.assertIn(b"TSMHH_ProcessingDepot.sub", files["filelist.xml"])
        new = snapshot(files)
        self.assertEqual(new["bindings"]["room:35"], "tsmhh_room_receiving")
        self.assertEqual(new["bindings"]["room:tsmhh_depot_module:35"], "tsmhh_depot_parts")
        for key in ("room:tsmhh_depot_module:35", "module:tsmhh_depot_module",
                    "gate:tsmhh_depot_armament", "gate:tsmhh_electronics_insert"):
            changed = deepcopy(new)
            del changed["bindings"][key]
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "Migration"):
                compare(new, changed)

    def test_gate_checks_recent_bindings_even_when_reporting_old_release(self):
        candidate = current_snapshot(ROOT / "package")
        candidate["bindings"]["module:tsmhh_manufacturing_module"]["research"] = []
        with patch("tools.compatibility.current_snapshot", return_value=candidate):
            with self.assertRaisesRegex(ValueError, "Migration required for module"):
                check_compatibility(ROOT / "package", BASE)

    def test_pinned_baseline_rejects_silent_regeneration(self):
        data = self.directory / "data"
        data.mkdir()
        (data / "compatibility_040.json").write_text("{}", encoding="utf8")
        with self.assertRaisesRegex(ValueError, "baseline"):
            baseline(self.directory)
        (data / "compatibility_040.json").write_bytes((ROOT / "data/compatibility_040.json").read_bytes())
        (data / "compatibility_050.json").write_text("{}", encoding="utf8")
        with self.assertRaisesRegex(ValueError, "baseline"):
            baseline(self.directory, "0.5.0")
        with self.assertRaisesRegex(ValueError, "Unknown source"):
            baseline(self.directory, "0.9.9")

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

    def test_recent_save_uses_recent_switch_ids_and_unknowns_block_staging(self):
        raw = b"""<Gamesession selectedcontentpackagenames="T.S.M. Home &amp; Harbor">
          <Research prefab="tsmhh_forming" isfinished="true"/>
          <AccumulatedItem identifier="tsmhh_blank"/>
          <ResourceGenerator ItemPrefabIdentifier="tsmhh_forming_bench" DisabledConversions="2587421286"/>
        </Gamesession>"""
        save = self.directory / "case.save"
        save.write_bytes(gzip.compress(entry("gamesession.xml", raw)))
        result = check_upgrade(save=save)
        self.assertFalse(result["source_verified"])
        self.assertEqual(result["save"]["unknown"], 0)
        switch, = result["save"]["switches"]
        self.assertFalse(switch["enabled"])
        self.assertEqual(switch["product"], "tsmhh_blank")
        self.assertIn("target", switch)
        self.assertEqual(check_upgrade(save=save, version=BASE)["save"]["unknown"], 3)
        folder = self.directory / "rejected"
        with patch("tools.check_upgrade.select_source", return_value=(self.old, {"filelist.xml": b"old"})):
            with self.assertRaisesRegex(ValueError, "unknown save"):
                check_upgrade(self.directory / "old.zip", save, folder)
        self.assertFalse(folder.exists())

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

    def test_source_detection_checks_files_not_declared_version(self):
        package = self.directory / "old.zip"
        for version, other in ((BASE, LATEST), (LATEST, BASE)):
            files = {"filelist.xml": b"same name", "Map/Room.sub": version.encode()}
            with ZipFile(package, "w") as archive:
                for key, data in files.items():
                    archive.writestr("TSMHomeHarbor/" + key, data)
            with self.assertRaisesRegex(ValueError, "Unknown source"):
                select_source(ROOT, package, None)
            release = dict(baseline(version=version), digest=package_digest(files))
            known = {version: release, other: baseline(version=other)}
            known.setdefault("0.5.0", baseline(version="0.5.0"))
            with patch("tools.check_upgrade.baseline", side_effect=lambda root, v: known[v]):
                self.assertEqual(select_source(ROOT, package, None), (release, files))
                self.assertEqual(select_source(ROOT, package, version), (release, files))
                with self.assertRaisesRegex(ValueError, "differs"):
                    select_source(ROOT, package, other)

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
