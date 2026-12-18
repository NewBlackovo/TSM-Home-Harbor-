"""Fit the optional depot to the owner's existing shell. No art or game files needed."""
from copy import deepcopy
import gzip
from io import BytesIO
from xml.etree import ElementTree as ET

if __package__:
    from .model import LOT, require
else:
    from model import LOT, require

DEPOT_PATH = "Map/TSMHH_ProcessingDepot.sub"
DEPOT_SLOT = "tsmhh_depot_slot"
DEPOT_SWAP = "tsmhh_depot_swap"
UPGRADES = ("electronics", "armament")
LOCKERS = {
    "parts": ("部件", "Parts", "133,202,188,255"),
    "ammo": ("弹药", "Ammo", "232,180,115,255"),
    "gear": ("装备", "Gear", "142,181,224,255"),
}
CAPACITY = 20
# Stable map IDs, top-left coordinates, display sizes and localized labels.
EQUIPMENT = {
    "71": ("tsmhh_forming_bench", (-524, 84, 208, 168), "forming"),
    "36": (DEPOT_SLOT, (-312, 103, 86, 186), "auxa"),
    "105": (DEPOT_SLOT, (-222, 103, 86, 186), "auxb"),
    "35": ("tsmhh_depot_parts", (-130, 104, 87, 187), "parts"),
    "44": ("tsmhh_depot_ammo", (-39, 104, 87, 187), "ammo"),
    "72": ("tsmhh_depot_gear", (169, 99, 87, 187), "gear"),
}


def storage_groups(lines, recipes):
    """Give each product exactly one eligible locker. Never include upstream tags."""
    groups = {key: [] for key in LOCKERS}
    groups["parts"].append(LOT)
    for line in lines:
        for code in line["products"]:
            spec = recipes[code]
            if spec["kind"] == "part":
                group = "parts"
            elif (line["category"] in {"ammunition", "specialty"}
                  or line["key"] in {"naval", "grenades"} or spec["amount"] > 1):
                group = "ammo"
            else:
                group = "gear"
            groups[group].append(code)
    packed = [k for items in groups.values() for k in items]
    require(set(packed) == set(recipes) | {LOT} and len(packed) == len(set(packed)),
            "Depot storage must partition production")
    return groups


def depot_layout(shell, settings, prefabs):
    """Derive an unstocked, distinct module without copying old station state."""
    room = deepcopy(shell)
    room.attrib.update(name="TSMHH_ProcessingDepot", flags="tsmhh_depot_module",
                       price=str(settings["price"]), MaxCount=str(settings["limit"]))
    nodes = {n.get("ID"): n for n in room}
    # Remove the original work area and the two powered manual devices' leads.
    for key in (*EQUIPMENT, "56", "58", "60", "73", "74", "83", "84"):
        room.remove(nodes[key])
    for port in nodes["46"].find("ConnectionPanel"):
        for link in port.findall("link"):
            if link.get("w") in ("83", "84"):
                port.remove(link)
    # Keep the battery accessible below the junction box, clear of the gear locker.
    nodes["49"].set("rect", "264,-24,59,62")
    nodes["81"].set("rect", "275,-48,42,16")
    nodes["81"].find("Wire").set("nodes", "296;-56;264;32")
    for ordinal, (number, (key, rect, label)) in enumerate(EQUIPMENT.items()):
        prefab = prefabs[key]
        item = ET.SubElement(room, "Item", name="", identifier=key, ID=number,
                             rect=",".join(map(str, rect)), Scale=prefab.get("scale"),
                             Tags=prefab.get("tags"), SpriteColor=prefab.get("spritecolor"),
                             AllowSwapping=str(key == DEPOT_SLOT))
        cabinet = prefab.find("ItemContainer")
        if cabinet is not None:
            container = deepcopy(nodes["35"].find("ItemContainer"))
            container.set("contained", "," * (int(cabinet.get("capacity")) - 1))
            item.append(container)
        x, y, width, _ = rect
        sign = deepcopy(nodes["60"])
        sign.attrib.update(ID=str(106 + ordinal), rect=f"{x+2},{y-48},{width-4},22",
                           AllowSwapping="False")
        sign.find("ItemLabel").set("Text", "tsmhh.label." + label)
        room.append(sign)
    return room


def depot_bytes(shell, settings, prefabs):
    buffer = BytesIO()
    with gzip.GzipFile(fileobj=buffer, mode="wb", mtime=0) as stream:
        stream.write(ET.tostring(depot_layout(shell, settings, prefabs),
                                 encoding="utf-8", xml_declaration=True))
    return buffer.getvalue()
