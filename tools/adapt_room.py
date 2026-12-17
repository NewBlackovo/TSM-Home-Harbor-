"""Recreate the checked-in room from the two owner-supplied files, offline only."""
import argparse
import gzip
import hashlib
from io import BytesIO
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile

if __package__:
    from .room import DESK, RECEIVER, ROOM_PATH, SLOT, SLOT_RECT
else:
    from room import DESK, RECEIVER, ROOM_PATH, SLOT, SLOT_RECT

ORIGINAL = "218b3499ee3b7b39c8765a4138db6cb8afcf3108bc43049b80acd6eac4684eab"
BETA = "811bf7f3b7c5df1a76ce900c8aefff99a6736514c1a28796d79826cd0dd89ec9"
PACKAGE = Path(__file__).resolve().parents[1] / "package"


def verified(path, digest):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("Source changed. Review the layout and migration before importing.")
    return data


def adapt(original, beta):
    source = ET.fromstring(gzip.decompress(verified(original, ORIGINAL)))
    with ZipFile(BytesIO(verified(beta, BETA))) as archive:
        member = archive.read("TSM Home & Harbor/Content/Map/TSMHH_ManufacturingRoom.sub")
    room = ET.fromstring(gzip.decompress(member))
    room.set("MaxCount", "1")
    room.set("price", "2450")
    # Keep the author's geometry. The matching beta supplies the hull and utilities.
    structures = {n.get("ID"): n for n in source.findall("Structure")}
    if len(structures) != 49 or len(room.findall("Structure")) != len(structures):
        raise ValueError("Unexpected structure count")
    for i, part in enumerate(room):
        if part.tag == "Structure":
            template = structures[part.get("ID")]
            if ET.tostring(template).strip() != ET.tostring(part).strip():
                raise ValueError("Geometry mismatch")
            room[i] = template
    # The DLC measures Bounds using item rectangles, including otherwise invisible wires.
    for item in room.findall("Item"):
        wire = item.find("Wire")
        if wire is not None:
            x, y = map(int, wire.get("nodes").split(";")[:2])
            item.set("rect", f"{x - 21},{y + 8},42,16")
    prefabs = {i.get("identifier"): i for i in ET.parse(PACKAGE / "Map/RoomItems.xml").getroot()}
    by_id = {n.get("ID"): n for n in room}
    # Item.Load reads name.Value even for items resolved by identifier.
    by_id["105"].set("name", "")
    # WayPoint.Load reads the top-left corner of a 16 x 16 cell. Both end
    # nodes should be 8 units inside the hull and still inside their door.
    by_id["97"].set("x", "328")
    by_id["36"].set("rect", ",".join(map(str, SLOT_RECT)))
    for number, key in (("35", RECEIVER), ("36", SLOT), ("105", DESK)):
        item = by_id[number]
        item.attrib.update(identifier=key, Tags=prefabs[key].get("tags"),
                           SpriteColor=prefabs[key].get("spritecolor"),
                           AllowSwapping=str(key == SLOT))
    container = by_id["35"].find("ItemContainer")
    container.set("contained", "," * 19)
    by_id["36"].remove(by_id["36"].find("ItemContainer"))
    # Keep labels within their own footprints and translate through the game's text tags.
    for number, label, rect in (("56", "research", "171,56,83,22"),
                                ("58", "receiving", "-102,54,83,22"),
                                ("60", "bay", "-190,54,83,22")):
        item = by_id[number]
        item.attrib.update(rect=rect, SpriteDepth="0.025", SpriteColor="30,46,59,255")
        item.find("ItemLabel").attrib.update(Text="tsmhh.label." + label, IgnoreLocalization="False")
    room.remove(by_id["59"])  # The old duplicate label covered the receiving cabinet.
    data = BytesIO()
    with gzip.GzipFile(fileobj=data, mode="wb", mtime=0) as stream:
        stream.write(ET.tostring(room, encoding="utf-8", xml_declaration=True))
    return data.getvalue()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("original", type=Path)
    parser.add_argument("beta", type=Path)
    args = parser.parse_args()
    output = PACKAGE / ROOM_PATH
    output.write_bytes(adapt(args.original, args.beta))
    print(hashlib.sha256(output.read_bytes()).hexdigest(), output.name)
