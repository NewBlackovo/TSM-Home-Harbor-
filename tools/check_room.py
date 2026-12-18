"""Offline contracts for the hand-authored room, base items and native swaps."""
import gzip
import hashlib
import json
from collections import Counter, defaultdict
from xml.etree import ElementTree as ET

if __package__:
    from .industry import require
    from .room import DESK, LABELS, MODULE, RECEIVER, ROOM_PATH, SLOT, SWAP
else:
    from industry import require
    from room import DESK, LABELS, MODULE, RECEIVER, ROOM_PATH, SLOT, SWAP


def geometry(node):
    return [node.tag, sorted(node.attrib.items()), [geometry(child) for child in node]]


def check_layout(room, prefabs):
    require(room.get("type") == "OutpostModule" and room.get("flags") == MODULE
            and room.get("initialsuppliesspawned") == "true" and room.get("MaxCount") == "1"
            and room.get("GapPositions") == "Right, Left" and room.get("dimensions") == "1136,304",
            "Module header mismatch")
    require(Counter(n.tag for n in room) ==
            {"Structure": 49, "Item": 31, "Hull": 1, "WayPoint": 12, "Gap": 2}, "Room inventory")
    parts = {n.get("ID"): n for n in room}
    require(len(parts) == len(room) and None not in parts, "Duplicate entity ID")
    shapes = [geometry(n) for n in room.findall("Structure")]
    digest = hashlib.sha256(json.dumps(shapes, separators=(",", ":")).encode()).hexdigest()
    require(digest == "a1c460874aef941ca47310ff6b48f08d0d79d102ed78759f5e6ca1b1d5e92903",
            "Original structure changed")
    hull = room.find("Hull")
    require(hull.get("rect") == "-745,120,1089,208" and hull.get("water") == "0"
            and hull.get("Oxygen") == "226512", "Unsafe hull")
    for n in room.findall("Item"):
        require("name" in n.attrib, "Missing native item name attribute")
        x, y, w, h = map(int, n.get("rect").split(","))
        require(-769 <= x < x+w <= 370 and -136 <= y-h < y <= 168, "Item outside room")
        for container in n.findall("ItemContainer"):
            expected = "43" if n.get("ID") == "42" else ""
            require(container.get("contained", "").strip(",") == expected
                    and container.get("AutoFill", "False").lower() == "false", "Unexpected initial stock")
    require({n.get("ID"): n.get("identifier") for n in room.findall("Item")
             if n.get("identifier").startswith("tsmhh_")} == {"35": RECEIVER, "36": SLOT, "105": DESK},
            "Unbound room equipment")
    for number, key in (("35", RECEIVER), ("36", SLOT), ("105", DESK)):
        entity = parts[number]
        require(entity.get("AllowSwapping") == str(key == SLOT) and entity.get("Tags") == prefabs[key].get("tags")
                and entity.get("SpriteColor") == prefabs[key].get("spritecolor")
                and entity.get("linked") is None, "Invalid room equipment")
    require(parts["36"].find("ItemContainer") is None and
            parts["35"].find("ItemContainer").get("contained") == "," * 19, "Invalid cabinet")
    width, height = map(int, parts["36"].get("rect").split(",")[2:])
    require(width % 2 == height % 2 == 0, "Half-pixel swap center")
    for part in prefabs.values():
        swap = part.find("SwappableItem")
        if swap is not None:
            sprite = part.find("Sprite")
            size = tuple(map(int, sprite.get("sourcerect").split(",")[2:]))
            require(float(part.get("scale")) == float(parts["36"].get("Scale")) == 0.5
                    and size == (width*2, height*2) and swap.get("origin") == f"{width},{height}",
                    "Inconsistent swap geometry")
    require({n.get("Text") for n in room.iter("ItemLabel")} ==
            {key for key in LABELS if key.startswith("tsmhh.label.")}, "Room signage")
    linked = {n.get("ID"): n.get("linked") for n in room.findall("Item") if n.get("linked")}
    require(linked == {"44": "71", "71": "44", "53": "79", "54": "80", "98": "79,80",
                       "99": "100", "100": "99"}, "Room links")
    require([parts[k].get("identifier") for k in ("42", "43", "44", "46", "48", "49", "98")] ==
            ["extinguisherbracket", "extinguisher", "securesteelcabinet", "junctionbox",
             "lightfluorescentl02", "shuttlebattery", "junctionbox"], "Missing utilities")
    require([parts[k].get("identifier") for k in ("71", "72", "73", "99", "100", "101")] ==
            ["tsm_fabricator", "tsm_fabricator_quality", "tsm_fabricator_skin",
             "outpostoxygenerator", "vent", "smallpump"], "Missing equipment")
    for gap, door, rect in (("79", "53", "332,120,24,208"), ("80", "54", "-757,120,24,208")):
        require(parts[gap].tag == "Gap" and parts[gap].get("IsDisabled") == "false"
                and parts[gap].get("rect") == parts[door].get("rect") == rect
                and parts[door].get("identifier") == "windoweddoorwbuttons", "Invalid door")
    points = sorted(room.findall("WayPoint"), key=lambda p: int(p.get("x")))
    for i, point in enumerate(points):
        x, y = int(point.get("x")), int(point.get("y"))
        neighbors = {p.get("ID") for p in points[max(0, i-1):i+2] if p is not point}
        links = {v for k, v in point.attrib.items() if k.startswith("linkedto")}
        # Keep the full 16 x 16 waypoint inside the hull, with end centers in the door gaps.
        require(-745 <= x <= 344 - 16 and -88 + 16 <= y <= 120
                and (i != 0 or x + 8 < -733) and (i != 11 or x + 8 > 332)
                and point.get("spawn") == "Path"
                and links == neighbors and point.get("gap") == {0: "80", 11: "79"}.get(i),
                "Broken path between doors")
    wires = {i for i, n in parts.items() if n.find("Wire") is not None}
    edges = defaultdict(list)
    for n in room.findall("Item"):
        for port in n.findall("ConnectionPanel/*"):
            for link in port.findall("link"):
                edges[link.get("w")].append((link.get("i"), n.get("ID"), port.get("name")))
    expected = {"81": ("49", "power_out", "46"), "82": ("48", "power", "46"),
                "83": ("72", "power_in", "46"), "84": ("71", "power_in", "46"),
                "102": ("46", "power", "98"), "103": ("99", "power_in", "98"),
                "104": ("101", "power_in", "98")}
    require(wires == set(edges) == set(expected) and all(
        sorted(edges[k]) == [("0", a, port), ("1", b, "power")] for k, (a, port, b) in expected.items()),
        "Invalid power connections")


def validate_room(package, roots, techs):
    module, = roots["Map/Modules.xml"]
    require(module.get("identifier") == MODULE and module.get("modulefile") == "%ModDir%/" + ROOM_PATH
            and module.find("RequiredResearch").get("identifier") == "engineering"
            and module.get("MaxCountPerCategory") == "1", "Invalid construction gate")
    prefabs = {n.get("identifier"): n for n in roots["Map/RoomItems.xml"]}
    expected = {key + "_insert": key for key in techs}
    swaps = roots["Map/SwappableInfos.xml"]
    require(len(swaps) == len(expected) and {n.get("SwappableItem"): n.get("RequiredTechnology") for n in swaps} == expected
            and set(prefabs) == {RECEIVER, DESK, SLOT, *expected}, "Invalid swap gate")
    for key, tech in expected.items():
        part = prefabs[key]
        swap = part.find("SwappableItem")
        require(swap.get("swapidentifier") == SWAP and swap.get("replacementonuninstall") == SLOT
                and part.find("ItemContainer") is None, "Unsafe uninstall")
        station = roots["Items.xml"].find(f"Item[@identifier='{tech}_bench']/WorkstationComponent")
        require(geometry(part.find("WorkstationComponent")) == geometry(station), "Room recipe drift")
    require(prefabs[DESK].find(".//ResourceGenerator").get("unlockresearchtiers") == "basic",
            "Room bypasses research tier")
    outputs = {n.get("item") for key in expected for n in prefabs[key].iter("ProducedItem")}
    cabinet = prefabs[RECEIVER].find("ItemContainer")
    require(cabinet.get("capacity") == "20" and cabinet.get("autofill") == "false"
            and set(cabinet.find("Containable").get("items").split(",")) == outputs | {"tsmhh_supplylot"},
            "Unexpected receiving whitelist")
    supply = prefabs[RECEIVER].find("WorkstationComponent/ResourceGenerator")
    require(supply.get("MaximumRecipesPerTick") == "1" and len(supply) == 2, "Room supply projects")
    for recipe, count in zip(supply, (1, 4)):
        output = recipe.find("ProducedItem")
        require(recipe.get("resource") == "goods_mining" and recipe.get("OutputResource") == "workstation_goods"
                and recipe.get("EnabledByDefault") == "false" and output is not None
                and output.get("item") == "tsmhh_supplylot" and output.get("Amount") == str(count)
                and output.get("DisplayNameTag") == ("tsmhh.recipe.bulklot" if count == 4 else None)
                and [(n.get("item"), n.get("amount")) for n in recipe.findall("ConsumedItem")] ==
                [("steel", str(count * 2)), ("plastic", str(count))], "Room supply project")
    try:
        room = ET.fromstring(gzip.decompress((package / ROOM_PATH).read_bytes()))
    except (OSError, EOFError, ET.ParseError) as error:
        raise ValueError("Invalid compressed module") from error
    check_layout(room, prefabs)
    return set(LABELS) | {f"{prefix}.{i}" for i in prefabs for prefix in ("entityname", "entitydescription")}
