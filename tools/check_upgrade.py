"""HH-14. Audit a supported release, optionally creating a separate fresh install and rollback copy.

No in-place upgrade, save editing, game directory discovery or network access.
"""
import argparse
import gzip
import json
import re
import struct
import sys
from hashlib import sha256
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import BadZipFile, ZipFile

if __package__:
    from .model import ROOT, load, require
    from .build import validate
    from .compatibility import LATEST, RELEASES, SCHEMA, baseline, check_compatibility, package_digest
else:
    from model import ROOT, load, require
    from build import validate
    from compatibility import LATEST, RELEASES, SCHEMA, baseline, check_compatibility, package_digest

PREFIX = "TSMHomeHarbor/"
MAX_FILE = 4 * 1024**2
MAX_XML = 64 * 1024**2
MAX_SAVE = 512 * 1024**2


def _read_package(source):
    """Read small packages without extracting arbitrary ZIP members or following file links."""
    files = {}

    def add(key, size, reader):
        require(key and key not in files and len(files) < 128 and size <= MAX_FILE,
                "Duplicate, oversized or unexpected package entry")
        require(not key.startswith("/") and "\\" not in key and ":" not in key and
                not set(key.split("/")) & {"", ".", ".."}, "Unsafe package path")
        files[key] = reader()

    if source.is_dir():
        for path in source.rglob("*"):
            relative = path.relative_to(source)
            require(path.resolve() == source.resolve() / relative, "Unexpected package link")
            if path.is_file():
                add(relative.as_posix(), path.stat().st_size, path.read_bytes)
    else:
        with ZipFile(source) as archive:
            for record in archive.infolist():
                if record.is_dir():
                    continue
                require(record.filename.startswith(PREFIX), "Unexpected add-on ZIP root")
                add(record.filename[len(PREFIX):], record.file_size, lambda: archive.read(record))
    return files


def verify_package(source, expected):
    files = _read_package(source)
    require(package_digest(files) == expected["digest"], "Source differs from reviewed package")
    return files


def select_source(root, source, version):
    """Only an exact reviewed package digest can identify the release automatically."""
    if version is not None or not source:
        old = baseline(root, LATEST if version is None else version)
        return old, verify_package(source, old) if source else None
    files = _read_package(source)
    fingerprint = package_digest(files)
    for release in RELEASES:
        old = baseline(root, release)
        if old["digest"] == fingerprint:
            return old, files
    raise ValueError("Unknown source package. Use an unmodified reviewed release")


def session_xml(source):
    """Only read gamesession.xml. Native .save stores length-prefixed UTF-16LE names in gzip."""
    require(source.is_file() and source.stat().st_size <= MAX_SAVE, "Missing or oversized save")
    if source.suffix.lower() == ".xml":
        require(source.stat().st_size <= MAX_XML, "Oversized session XML")
        return source.read_bytes()
    require(source.suffix.lower() == ".save", "Expected .save or gamesession.xml")
    session, total = None, 0
    names = set()
    with gzip.open(source, "rb") as archive:
        while True:
            header = archive.read(4)
            if not header:
                break
            require(len(header) == 4, "Truncated save header")
            length = struct.unpack("<I", header)[0]
            require(0 < length <= 1024 and len(names) < 4096, "Invalid save directory")
            name = archive.read(length * 2).decode("utf-16-le").casefold()
            require(name not in names, "Ambiguous save entry")
            names.add(name)
            header = archive.read(4)
            require(len(header) == 4, "Missing entry size")
            size = struct.unpack("<I", header)[0]
            total += size
            require(total <= MAX_SAVE, "Oversized decompressed save")
            if name == "gamesession.xml":
                require(size <= MAX_XML, "Oversized session XML")
                session = archive.read(size)
                require(len(session) == size, "Truncated session XML")
            else:
                while size:
                    block = archive.read(min(size, 1024**2))
                    require(block, "Truncated save entry")
                    size -= len(block)
    require(session, "No gamesession.xml found")
    return session


def audit_save(raw, old, changes):
    """Export known identifiers, counts and switch intent only. Never include names or stored XML."""
    require(b"<!doctype" not in raw.lower(), "Unexpected DTD in session")
    root = ET.fromstring(raw)
    require(root.tag.lower() == "gamesession" and
            old["name"] in root.get("selectedcontentpackagenames", "").split("|"),
            "Expected an isolated campaign with the add-on enabled")
    hashes = {str(v): key for key, v in old["native"].items()}
    changed, retired = set(changes["changed_recipes"]), set(changes["retired"])
    choices, completed, states = [], [], {}
    unknown = 0
    for node in root.iter():
        if node.tag == "Research" and node.get("prefab", "").startswith("tsmhh_"):
            key = node.get("prefab")
            if key not in old["ids"]["technologies"]:
                unknown += 1
            elif node.get("isfinished", "").lower() == "true":
                completed.append(key)
        if node.tag == "AccumulatedItem" and node.get("identifier", "").startswith("tsmhh_"):
            if node.get("identifier") not in old["ids"]["items"]:
                unknown += 1
        if node.tag == "Data" and node.get("key", "").startswith("tsmhh_"):
            key, value = node.get("key"), node.get("value")
            if key not in old["ids"]["states"]:
                unknown += 1
                continue
            require(value in ["0"] + old["bindings"]["state:" + key][1:], "Unknown order state")
            states[key] = int(value)
        station = node.get("ItemPrefabIdentifier", "")
        if node.tag != "ResourceGenerator" or not station.startswith("tsmhh_"):
            continue
        if station not in old["ids"]["items"]:
            unknown += 1
            continue
        for flag in ("EnabledConversions", "DisabledConversions"):
            for token in re.findall(r"[^,;\s]+", node.get(flag, "")):
                key = hashes.get(token)
                if not key or key not in old["stations"].get(station, ()):
                    unknown += 1
                    continue
                action = "retired" if key in retired else "review" if key in changed else "unchanged"
                choices.append(dict(station=station, product=key, enabled=flag == "EnabledConversions", action=action))
    return dict(completed=sorted(completed), states=states, switches=choices, unknown=unknown)


def review_switches(choices, plan):
    """Project legacy switch intent onto the new bill of materials, never onto a live archive."""
    require(plan.get("schema") == 1, "Unsupported production plan schema")
    for choice in choices:
        key = choice["product"]
        if choice["action"] == "retired" or key not in plan["recipes"]:
            continue
        recipe = plan["recipes"][key]
        choice["target"] = {k: recipe[k] for k in ("inputs", "amount", "cap")}


def stage(destination, previous, package, report, save=None):
    """Write only below a new directory. Restore copies are never mixed into the new install."""
    require(not destination.is_symlink(), "Do not stage through a link")
    destination = destination.resolve()
    require(ROOT.resolve() not in (destination, *destination.parents), "Stage outside the source checkout")
    require(package.resolve() not in destination.parents, "Do not stage inside the new package")
    require(not destination.exists(), "Stage must be a new directory")
    destination.mkdir()
    for folder, files in (("rollback", previous),
                          ("candidate", {p.relative_to(package).as_posix(): p.read_bytes()
                                         for p in package.rglob("*") if p.is_file()})):
        for key, data in files.items():
            path = destination / folder / "TSMHomeHarbor" / key
            require((destination / folder / "TSMHomeHarbor") in path.resolve().parents,
                    "Unexpected package staging path")
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("xb") as writer:
                writer.write(data)
            require(path.read_bytes() == data, "Package copy failed verification")
    if save:
        backup = destination / "rollback" / "campaign"
        backup.mkdir()
        sidecar = save.with_name(save.stem + "_CharacterData.xml")
        for path in ([save, sidecar] if sidecar.exists() else [save]):
            require(path.is_file() and not path.is_symlink() and path.stat().st_size <= MAX_SAVE,
                    "Expected a regular campaign file")
            target = backup / path.name
            with path.open("rb") as reader, target.open("xb") as writer:
                for block in iter(lambda: reader.read(1024**2), b""):
                    writer.write(block)
            require(digest(path) == digest(target), "Backup copy failed verification")
    with (destination / "upgrade.json").open("x", encoding="utf8") as output:
        json.dump(report, output, indent=2, ensure_ascii=False)


def digest(path):
    fingerprint = sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024**2), b""):
            fingerprint.update(block)
    return fingerprint.hexdigest()


def check_upgrade(source=None, save=None, destination=None, root=ROOT, version=None):
    package = root / "package"
    validate(package)
    old, previous = select_source(root, source, version)
    report = dict(schema=SCHEMA, source_verified=bool(previous), **check_compatibility(package, old["version"]))
    if save:
        report["save"] = audit_save(session_xml(save), old, report)
        review_switches(report["save"]["switches"], load(root, "production_index"))
    if destination:
        require(source and previous, "Staging requires --from-package")
        require(not save or save.suffix.lower() == ".save", "Staging requires a complete .save archive")
        require(source.resolve() not in destination.resolve().parents, "Do not stage inside the old package")
        require(not report.get("save", {}).get("unknown"), "Review unknown save references before staging")
        stage(destination, previous, package, report, save)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--from-package", type=Path, help="Identify and verify a released directory or ZIP")
    parser.add_argument("--from-version", choices=tuple(RELEASES),
                        help=f"Require this release. Without a package the default is {LATEST}")
    parser.add_argument("--save", type=Path, help="Inspect an isolated test .save or exported session XML")
    parser.add_argument("--stage", type=Path, help="Create a new staging directory outside the checkout")
    args = parser.parse_args()
    try:
        result = check_upgrade(args.from_package, args.save, args.stage, version=args.from_version)
    except (ValueError, ET.ParseError, OSError, BadZipFile, EOFError) as exc:
        parser.exit(2, f"Upgrade check stopped: {exc}\n")
    print(json.dumps(result, indent=2, ensure_ascii=sys.stdout.encoding != "utf-8"))


if __name__ == "__main__":
    main()
