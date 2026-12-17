"""Recheck the two private reference files locally. Never extract or print source assets."""
import argparse
import gzip
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile

if __package__:
    from .adapt_room import adapt, PACKAGE
    from .industry import ROOT, load, require
    from .room import ROOM_PATH
else:
    from adapt_room import adapt, PACKAGE
    from industry import ROOT, load, require
    from room import ROOM_PATH


def review(original, beta, tsm):
    rebuilt = adapt(original, beta)
    require(gzip.decompress(rebuilt) == gzip.decompress((PACKAGE / ROOM_PATH).read_bytes()),
            "Checked-in room differs from the reviewed adaptation")
    with ZipFile(beta) as archive:
        def content(path):
            return archive.read("TSM Home & Harbor/Content/" + path)

        legacy = ET.fromstring(content("Items/Workstations.xml"))
        old_room = ET.fromstring(gzip.decompress(content(ROOM_PATH)))
        for xml in ("Research/Technologies", "Map/SwappableInfos", "Economy/Resources"):
            print(xml, len(ET.fromstring(content(xml + ".xml"))))
    for label, room in (("Original", ET.fromstring(gzip.decompress(original.read_bytes()))),
                        ("Beta", old_room), ("Adapted", ET.fromstring(gzip.decompress(rebuilt)))):
        print(label, {tag: len(room.findall(tag)) for tag in ("Structure", "Item", "Hull", "Gap", "WayPoint")},
              "Wires", len(list(room.iter("Wire"))))
    conversions = list(legacy.iter("ConvertItem"))
    products = {n.get("item") for n in legacy.iter("ProducedItem")}
    print("Conversions", len(conversions), "unique products", len(products),
          "default on", sum(n.get("EnabledByDefault") == "true" for n in conversions))
    print("Item checks across separate ledgers", sum(n.find("Requirement") is not None
          and n.get("resource") != n.get("OutputResource") for n in conversions))
    tsm_defs = set()
    for entry in ET.parse(tsm / "filelist.xml").getroot().findall("Item"):
        path = entry.get("file")
        require(path.startswith("%ModDir%/"), "Unknown item path")
        for item in ET.parse(tsm / path[len("%ModDir%/"):]).getroot():
            key = item.get("identifier", item.tag).lower()
            tsm_defs.add(key)
    current = set(load(ROOT, "approved")["products"])
    found = products & tsm_defs
    remaining = found - current
    print("Matched in TSM", len(found), "already approved", len(found & current),
          "remaining tsm_ candidates", sum(key.startswith("tsm_") for key in remaining),
          "other prefixes", sum(not key.startswith("tsm_") for key in remaining),
          "outside TSM", len(products - found))
    print("Adapted XML matches. Counts only, no candidate was approved.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("original", type=Path)
    parser.add_argument("beta", type=Path)
    parser.add_argument("tsm", type=Path)
    args = parser.parse_args()
    review(args.original, args.beta, args.tsm)
