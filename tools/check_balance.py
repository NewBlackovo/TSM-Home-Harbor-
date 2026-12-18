"""HH-05/08. Read-only base price and direct deconstruction audit."""
import argparse
from decimal import Decimal
from pathlib import Path
from xml.etree import ElementTree as ET

if __package__:
    from .check_install import ROOT, attributes, definitions, load, require
else:
    from check_install import ROOT, attributes, definitions, load, require


def index_items(game, tsm):
    items = {}
    for folder, manifest in ((game, "Content/ContentPackages/Vanilla.xml"), (tsm, "filelist.xml")):
        for registration in ET.parse(folder / manifest).getroot():
            if registration.tag.lower() != "item":
                continue
            path = registration.get("file").replace("%ModDir%/", "")
            for item in definitions(ET.parse(folder / path).getroot()):
                items[attributes(item).get("identifier", item.tag.lower())] = item
    return items


def find_component(items, key, name):
    visited = set()
    while key:
        require(key in items and key not in visited, f"Unknown or circular variant: {key}")
        visited.add(key)
        for node in items[key]:
            if node.tag.lower() == name:
                return node
        key = attributes(items[key]).get("variantof")
    return None


def price(items, key):
    node = find_component(items, key, "price")
    if node is not None and "baseprice" in attributes(node):
        return Decimal(attributes(node)["baseprice"])
    return None


def required_price(items, key):
    value = price(items, key)
    require(value is not None, f"Unpriced input: {key}")
    return value


def audit(items, costs, unit):
    priced = recycled = 0
    for key, lots in costs.items():
        listed = price(items, key)
        priced += listed is not None
        # Count explicit Item outputs, including repeated entries at high condition.
        # RequiredItem is an input. Treat all chance-based outputs as successful.
        table = find_component(items, key, "deconstruct")
        parts = [] if table is None else [attributes(n) for n in table if n.tag.lower() == "item"]
        recovered = sum(required_price(items, n["identifier"]) * Decimal(n.get("amount", "1"))
                        for n in parts)
        recycled += bool(parts)
        require(unit * lots >= max(listed or 0, recovered), f"Review lot price for {key}")
    return priced, recycled


def check(game, tsm):
    items = index_items(game, tsm)
    costs = {k: n for line in load(ROOT, "industry") for k, n in line["products"].items()}
    supply, crate = ET.parse(ROOT / "data/base.xml").findall(".//ConvertItem")
    unit = sum(required_price(items, n.get("item")) * int(n.get("amount"))
               for n in supply.findall("ConsumedItem")) / int(supply.find("ProducedItem").get("Amount"))
    priced, recycled = audit(items, costs, unit)
    audit(items, {crate.find("ProducedItem").get("item"): int(crate.find("ConsumedItem").get("amount"))}, unit)
    print(f"{len(costs)} products: {priced} base prices, {recycled} direct recovery tables + crate OK")
    print(f"{unit} marks per lot, {sum(costs.values())} lot equivalents for one of each, excluding batch rounding and construction")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("game", type=Path)
    parser.add_argument("tsm", type=Path)
    args = parser.parse_args()
    check(args.game, args.tsm)
