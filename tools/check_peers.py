"""HH-06: compare three installed add-on folders or ZIPs against this checkout.

Read only. Does not contact a server, use saved games or validate permissions.
"""
import argparse
from collections import Counter
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile

if __package__:
    from .build import ROOT, validate
else:
    from build import ROOT, validate

PREFIX = "TSMHomeHarbor/"


def fingerprint(key, data):
    if key.endswith((".xml", ".cs")):
        data = data.replace(b"\r\n", b"\n")
    return sha256(data).digest()


def inventory(path):
    if path.is_dir():
        files = {}
        for source in sorted(path.rglob("*")):
            if not source.is_file():
                continue
            key = source.relative_to(path).as_posix()
            if source.resolve() != path.resolve() / key or source.stat().st_size > 4_194_304:
                raise ValueError("Unexpected link or oversized file")
            files[key] = fingerprint(key, source.read_bytes())
        return files
    with ZipFile(path) as archive:
        keys = [f.filename for f in archive.infolist() if not f.is_dir()]
        if any(n != 1 for n in Counter(keys).values()):
            raise ValueError("Duplicate ZIP entries")
        if any(not k.startswith(PREFIX) or archive.getinfo(k).file_size > 4_194_304 for k in keys):
            raise ValueError("Unexpected ZIP root or oversized entry")
        return {k[len(PREFIX):]: fingerprint(k, archive.read(k)) for k in keys}


def check(server, client_a, client_b):
    package = ROOT / "package"
    version = validate(package)
    expected = inventory(package)
    errors = []
    for name, path in zip(("server", "client A", "client B"), (server, client_a, client_b)):
        actual = inventory(path)
        changed = [key for key in expected if actual.get(key) != expected[key]]
        extra = len(actual.keys() - expected.keys())
        if changed or extra:
            errors.append(f"{name}: {', '.join(changed) or 'no changes'}, {extra} extra files")
    if errors:
        raise ValueError("Different add-on files: " + " / ".join(errors))
    return f"{version}: {len(expected)} files match on all three inputs. File comparison only."


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for role in ("server", "client_a", "client_b"):
        parser.add_argument(role, type=Path)
    args = parser.parse_args()
    print(check(args.server, args.client_a, args.client_b))
