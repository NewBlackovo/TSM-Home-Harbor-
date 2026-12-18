"""Shared, dependency-free data readers and identifiers for content generators."""
import json
from xml.dom import minidom
from xml.etree import ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PREFIX = "tsmhh_"
LOT = PREFIX + "supplylot"
GOODS = "workstation_goods"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def unique(pairs):
    obj = dict(pairs)
    require(len(pairs) == len(obj), "Duplicate JSON key")
    return obj


def load(root, name):
    return json.loads((root / "data" / (name + ".json")).read_text(encoding="utf-8"),
                      object_pairs_hook=unique)


def serialize(root):
    for node in root.iter():
        if node.text and not node.text.strip():
            node.text = None
        node.tail = None
    return minidom.parseString(ET.tostring(root, encoding="utf-8")).toprettyxml(
        indent="  ", encoding="utf-8")
