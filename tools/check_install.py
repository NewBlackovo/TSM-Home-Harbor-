"""Read-only cross-check against a local installation. Never package external data."""
import argparse
import gzip
import hashlib
import json
import struct
from pathlib import Path
from xml.etree import ElementTree as ET

if __package__:
    from .build import ROOT, require, validate
    from .industry import load
    from .room import ROOM_PATH
else:
    from build import ROOT, require, validate
    from industry import load
    from room import ROOM_PATH


def find(root, tag, identifier):
    nodes = [node for node in root if node.tag.lower() == tag.lower()
             and node.get("identifier") == identifier]
    require(len(nodes) == 1, f"Missing or duplicate {tag} {identifier}")
    return nodes[0]


def signature(node):
    def canonical(n):
        return [n.tag.lower(), sorted((k.lower(), v.lower()) for k, v in n.attrib.items()),
                [canonical(c) for c in n]]
    data = json.dumps(canonical(node), separators=(",", ":")).encode()
    return hashlib.sha256(data).hexdigest()


def audit_products(tsm, manifest):
    approval = load(ROOT, "approved")
    require(manifest.get("modversion") == approval["tsm"], "Review new TSM version before building")
    products = approval["products"]
    seen = {}
    paths = {n.get("file") for n in manifest if n.tag.lower() == "item"}
    for path in sorted(paths):
        require(path.startswith("%ModDir%/"), "Unsupported source path")
        source = ET.parse(tsm / path[len("%ModDir%/"):]).getroot()
        for item in source:
            attrs = {k.lower(): v.lower() for k, v in item.attrib.items()}
            key = attrs.get("identifier", item.tag.lower())
            tags = {s.strip() for s in attrs.get("tags", "").split(",")}
            require(not (tags - {key}) & products.keys(), "TSM tag collides with an approved ID")
            if key not in products:
                continue
            require(key not in seen and attrs.get("hideinmenus") != "true", "Duplicate or hidden product")
            rules = [{k.lower(): v.lower() for k, v in f.attrib.items()} for f in item
                     if f.tag.lower() == "fabricate"]
            require(any(r.get("requiresrecipe", "false") == "false" and
                        set(r.get("suitablefabricators", "").split(",")) & {"fabricator", "tsm_fabricator"}
                        for r in rules), "Missing standard acquisition route")
            require(not any("reputation" in c.tag.lower() or
                            float(c.get("minleveldifficulty", "0")) > 0 for c in item.iter()),
                    "Progression restriction requires review")
            require(signature(item) == products[key]["signature"], "TSM definition changed. Re-audit required")
            seen[key] = products[key]["line"]
    require(set(seen) == set(products), "Missing TSM output definitions")
    print(f"TSM audit: {len(paths)} registered item files, {len(seen)} approved products")


def audit_room(game, pack, packages):
    # Structures may have arbitrary element names (e.g. decoration groups).
    room = ET.fromstring(gzip.decompress((pack / ROOM_PATH).read_bytes()))
    refs = {tag: {node.get("identifier").lower() for node in room.findall(tag)}
            for tag in ("Item", "Structure")}
    refs["Item"].update(n.get("item") for n in ET.parse(pack / "Map/Modules.xml").iter("ResourceCost"))
    refs["Item"].update(n.get("item") for n in ET.parse(pack / "Map/RoomItems.xml").iter("ProducedItem"))
    for directory, manifest in packages:
        for registration in manifest.iter():
            tag = registration.tag
            if tag not in refs or not registration.get("file"):
                continue
            path = registration.get("file")
            source = directory / path[len("%ModDir%/"):] if path.startswith("%ModDir%/") else game / path
            root = ET.parse(source).getroot()
            for node in (root if tag == "Structure" else root.iter()):
                if tag == "Item" and node.tag.lower() != "item":
                    continue
                attrs = {k.lower(): v.lower() for k, v in node.attrib.items()}
                refs[tag].discard(attrs.get("identifier", node.tag.lower()))
    require(not any(refs.values()), f"Missing room definitions: {refs}")
    print("Room structure, equipment, construction and production references OK")


def check(game, tsm):
    pack = ROOT / "package"
    validate(pack)
    dlc = game / "DLC/Home & Harbor"
    content = dlc / "Content"
    vanilla = ET.parse(game / "Content/ContentPackages/Vanilla.xml").getroot()
    harbor = ET.parse(dlc / "filelist.xml").getroot()
    missions = ET.parse(tsm / "filelist.xml").getroot()
    manifest = ET.parse(pack / "filelist.xml").getroot()
    require(vanilla.get("gameversion") == manifest.get("gameversion"), "Game version changed")
    require(harbor.get("steamappid") == manifest[1].get("SteamAppIds"), "DLC mismatch")
    require(missions.get("steamworkshopid") == manifest[0].get("ids") and
            missions.get("name") == manifest[0].get("names"), "TSM mismatch")
    print("Game", vanilla.get("gameversion"), "DLC", harbor.get("modversion"),
          "TSM", missions.get("modversion"))
    audit_products(tsm, missions)
    audit_room(game, pack, [(game, vanilla), (dlc, harbor), (tsm, missions), (pack, manifest)])
    containers = "items/containers/containers.xml"
    require(any(n.get("file") == "%ModDir%/" + containers for n in missions.findall("Item")),
            "TSM container file not registered")
    crate = find(ET.parse(tsm / containers).getroot(), "Item", "tsm_metalcrate")
    require(crate.find("Price/Price") is not None, "Recheck availability of the crate")
    tech = ET.parse(content / "Research/Technologies.xml").getroot()
    tree = ET.parse(content / "Research/TechnologyTree.xml").getroot()
    basic = find(tree, "Tier", "basic")
    rows = [row.get("prefabs").split(",") for row in basic.findall("Row")]
    chain = ["outpostessentials", "powergrid", "engineering"]
    for i, identifier in enumerate(chain):
        node = find(tech, "Technology", identifier)
        require(node.get("tier") == "basic" and identifier in rows[i], f"Tier change: {identifier}")
        if i:
            require(node.find("Prerequisite").get("identifiers") == chain[i-1] and
                    int(node.get("cost")) == 2*i, f"Research change: {identifier}")
        else:
            require(node.get("unlockedbydefault") == "true", "Check starting technology")
    workstations = ET.parse(content / "Items/Workstations.xml").getroot()
    manager = find(workstations.find("Override"), "Item", "outpostmanagerworkstation")
    gen = manager.find("WorkstationComponent/ResourceGenerator")
    require(gen.get("unlockresearchtiers") == "basic" and
            gen.find("ProducedResource").get("identifier") == "researchpoints", "Check research source")
    catalog = ET.parse(content / "Items/Tools/catalogs.xml").getroot()
    find(catalog, "Item", "blueprint")
    find(find(catalog, "Item", "devicecatalog").find("ItemCatalog"), "Category", "security")
    find(find(catalog, "Item", "devicecatalog").find("ItemCatalog"), "Category", "devicesmaintenance")
    resources = ET.parse(content / "Economy/Resources.xml").getroot()
    find(resources, "ItemResource", "workstation_goods")
    mining = find(resources, "ItemResource", "goods_mining")
    tags = {n.get("item") for n in mining.findall("Allow")}
    materials = ET.parse(game / "Content/Items/Materials/materials.xml").getroot()
    for name in ("steel", "plastic"):
        item = find(materials, "Item", name)
        attrs = {k.lower(): v for k, v in item.attrib.items()}
        require(tags.intersection(attrs["tags"].split(",")), f"Not accepted by mining: {name}")
    find(ET.parse(game / "Content/Items/Electricity/signalitems.xml").getroot(), "Item", "fpgacircuit")
    items = ET.parse(pack / "Items.xml")
    tree = ET.parse(pack / "TechnologyTree.xml")
    equipment = ET.parse(pack / "Map/RoomItems.xml")
    for sprite in (node for xml in (items, tree, equipment) for node in xml.findall(".//*[@texture]")):
        with (game / sprite.get("texture")).open("rb") as f:
            width, height = struct.unpack(">II", f.read(24)[16:24])
        x, y, w, h = map(int, sprite.get("sourcerect").split(","))
        require(0 <= x < x+w <= width and 0 <= y < y+h <= height, "Sprite outside texture")
    print("Research, catalog, materials, TSM output and sprite references OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("game", type=Path)
    parser.add_argument("tsm", type=Path)
    args = parser.parse_args()
    check(args.game, args.tsm)
