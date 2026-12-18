"""HH-24. Inventory of owner-supplied artwork. Never reads or copies stock art."""
import argparse
import csv
import io
from pathlib import Path
import struct
from xml.etree import ElementTree as ET

if __package__:
    from .model import ROOT, require, load
else:
    from model import ROOT, require, load

SHEETS = {"benches.png": (1664, 672), "inserts.png": (688, 744),
          "cabinets.png": (875, 374), "goods.png": (128, 640)}
GROUPS = ("logistics", "quartermaster", "industry", "security", "ammunition", "specialty")
FIXED = ("room_receiving", "room_research", "depot_parts", "depot_ammo", "depot_gear")
PORTABLE = ("dispatch", "supplylot", "blank", "fabric", "charge", "circuit", "optic", "mechanism", "laminate", "shield")


def inventory(root=ROOT):
    lines = load(root, "production_index")["lines"]
    categories = {x["key"]: x["category"] for x in lines}
    texts = ET.parse(root / "package/Texts/SimplifiedChinese.xml")
    sizes = {}
    for source in ("Items.xml", "Map/RoomItems.xml"):
        for item in ET.parse(root / "package" / source).getroot():
            key = item.get("identifier")
            for tag in ("Sprite", "InventoryIcon"):
                node = item.find(tag)
                if node is not None:
                    sizes[key, tag] = tuple(map(int, node.get("sourcerect").split(",")[-2:]))
    stream = io.StringIO()
    out = csv.writer(stream, lineterminator="\n")
    out.writerow(["图集", "宽", "高", "部件", "裁切X", "裁切Y", "裁切宽", "裁切高", "用途", "游戏标识", "中文名"])
    used = set()

    def bind(name, key, label, x, y, width, height, tag="Sprite"):
        identifier = "tsmhh_" + key
        require((identifier, tag) not in used and sizes.get((identifier, tag)) == (width, height),
                "Unknown, repeated or resized sprite " + key)
        w, h = SHEETS[name]
        require(x >= 0 and y >= 0 and x + width <= w and y + height <= h, "Outside sprite sheet")
        used.add((identifier, tag))
        out.writerow([name, w, h, tag, x, y, width, height, label, identifier,
                      texts.findtext("entityname." + identifier, identifier)])

    bind("benches.png", "packingbench", "备料", 0, 0, 416, 336)
    for key in ("room_slot", "depot_slot"):
        bind("inserts.png", key, "空安装位", 0, 0, 172, 372)
    for key, group in categories.items():
        slot = GROUPS.index(group) + 1
        name = texts.findtext("technologycategory.tsmhh_" + group)
        bind("benches.png", key + "_bench", name, slot % 4 * 416, slot // 4 * 336, 416, 336)
        slots = [key + "_insert"]
        if key in ("electronics", "armament"):
            slots.append("depot_" + key)
        for part in slots:
            bind("inserts.png", part, name, slot % 4 * 172, slot // 4 * 372, 172, 372)
    for i, key in enumerate(FIXED):
        bind("cabinets.png", key, "固定设备", i * 175, 0, 175, 374)
    for i, key in enumerate(PORTABLE):
        w, h = (48, 24) if i == 0 else (43, 30)
        bind("goods.png", key, "实体", 0, i * 64 + (64 - h) // 2, w, h)
        bind("goods.png", key, "物品栏", 64, i * 64, 64, 64, "InventoryIcon")
    require(used == set(sizes), "Unmapped item art")
    return stream.getvalue().encode("utf-8-sig")


def check_headers(directory):
    for name, size in SHEETS.items():
        with (directory / name).open("rb") as handle:
            head = handle.read(33)
        require(len(head) == 33 and head[:16] == b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR" and
                struct.unpack(">II", head[16:24]) == size and head[24:26] == bytes((8, 6)),
                f"{name} requires an 8-bit RGBA PNG of {size[0]} x {size[1]}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--check", type=Path, help="Optional directory containing four owner-supplied PNGs")
    args = cli.parse_args()
    if args.check:
        check_headers(args.check)
        print("PNG header dimensions and format match. Pixel alignment requires visual review.")
    target = ROOT / "dist" / "materials.csv"
    target.parent.mkdir(exist_ok=True)
    target.write_bytes(inventory())
    print(target)
