"""Read-only cross-check against a local installation. Never package external data."""
import argparse
import struct
from pathlib import Path
from xml.etree import ElementTree as ET

from build import ROOT, require, validate


def find(root, tag, identifier):
    nodes = [node for node in root if node.tag.lower() == tag.lower()
             and node.get("identifier") == identifier]
    require(len(nodes) == 1, f"Missing or duplicate {tag} {identifier}")
    return nodes[0]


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
    for sprite in items.findall(".//*[@texture]"):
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
