"""HH-14. Versioned save-facing identifiers, recipe bindings and upgrade checks."""
import gzip
import io
import json
from hashlib import sha256
from xml.etree import ElementTree as ET

if __package__:
    from .model import ROOT, load, require
    from .room import ROOM_PATH
else:
    from model import ROOT, load, require
    from room import ROOM_PATH

SCHEMA = 1
BASE = "0.4.0"
# Pin the reviewed release independently of package regeneration.
BASELINE_SHA256 = "2045e8737eab73d88903b3a8716cf2ad34e99868cd890fc5080c1cc159b135d4"


def baseline(root=ROOT):
    path = root / "data/compatibility_040.json"
    raw = path.read_bytes().replace(b"\r\n", b"\n")
    require(sha256(raw).hexdigest() == BASELINE_SHA256, "Unreviewed compatibility baseline")
    data = load(root, "compatibility_040")
    require(data["schema"] == SCHEMA and data["version"] == BASE, "Unsupported compatibility baseline")
    return data


def package_digest(files):
    """Ignore ZIP metadata, file ordering and XML checkout line endings."""
    hashes = {}
    for key, raw in files.items():
        if key.endswith(".xml"):
            raw = raw.replace(b"\r\n", b"\n")
        hashes[key] = sha256(raw).hexdigest()
    return sha256(json.dumps(hashes, sort_keys=True).encode()).hexdigest()


def signature(node):
    # Structural fingerprint for change detection only. It is NOT a DLC switch ID.
    def shape(n):
        return n.tag, sorted(n.attrib.items()), [shape(child) for child in n]
    return sha256(json.dumps(shape(node)).encode()).hexdigest()


def snapshot(files):
    """Summarize an already verified, in-memory set of add-on files."""
    manifest = ET.fromstring(files["filelist.xml"])
    identifiers, bindings, stations, recipes, research = {}, {}, {}, {}, {}

    def register(kind, key):
        names = identifiers.setdefault(kind, [])
        require(key and key not in names, f"Duplicate or missing {kind} ID")
        names.append(key)

    for entry in manifest.find("FileGroup"):
        if entry.tag in {"Conditional", "Text"}:
            continue
        path = entry.attrib["file"]
        require(path.startswith("%ModDir%/"), "External package registration")
        root = ET.fromstring(files[path[9:]])
        if entry.tag == "Item":
            for node in root:
                key = node.attrib["identifier"]
                register("items", key)
                swap = node.find("SwappableItem")
                if swap is not None:
                    bindings["swap:" + key] = [swap.get("swapidentifier"), swap.get("replacementonuninstall")]
                for recipe in node.iter("ConvertItem"):
                    output, = recipe.findall("ProducedItem")
                    product = output.attrib["item"]
                    # The supply locker has two separate switches for the same output.
                    if product == "tsmhh_supplylot" and output.get("Amount") != "1":
                        product += "@" + output.attrib["Amount"]
                    station = stations.setdefault(key, [])
                    require(product not in station, f"Ambiguous conversion at {key}")
                    station.append(product)
                    digest = signature(recipe)
                    require(recipes.setdefault(product, digest) == digest, f"Route mismatch for {product}")
        elif entry.tag == "Technology":
            for node in root:
                key = node.attrib["identifier"]
                register("technologies", key)
                research[key] = signature(node)
        elif entry.tag == "TechnologyTree":
            register("trees", root.get("identifier"))
        elif entry.tag in {"OutpostCatalog", "PurchasableOutpostModules"}:
            for node in root:
                register(entry.tag, node.get("identifier"))
        elif entry.tag == "OutpostSwappableInfo":
            for node in root:
                bindings["gate:" + node.attrib["SwappableItem"]] = node.attrib["RequiredTechnology"]
        elif entry.tag == "RandomEvents":
            for node in root.findall("EventSet") + root.findall("EventPrefabs/ScriptedEvent"):
                register("events", node.get("identifier"))
            for gate in root.iter("CheckDataAction"):
                state = gate.attrib["identifier"]
                register("states", state)
                # Preserve the meaning of saved values, even when a new order is added.
                actions = [node for node in root.iter("SetDataAction") if node.get("identifier") == state]
                bindings["state:" + state] = [gate.get("condition")] + [node.get("value") for node in actions]
    with gzip.GzipFile(fileobj=io.BytesIO(files[ROOM_PATH])) as room:
        body = room.read(4_194_305)
    require(len(body) <= 4_194_304, "Oversized room")
    for node in ET.fromstring(body).findall("Item"):
        if node.get("identifier", "").startswith("tsmhh_"):
            bindings["room:" + node.attrib["ID"]] = node.attrib["identifier"]
    for values in [*identifiers.values(), *stations.values()]:
        values.sort()
    return dict(schema=SCHEMA, name=manifest.attrib["name"], version=manifest.attrib["modversion"],
                game=manifest.attrib["gameversion"], fresh=manifest.get("requiresfreshsave") == "True",
                digest=package_digest(files), ids=identifiers, bindings=bindings, stations=stations,
                recipes=recipes, research=research)


def retirement_plan(root):
    plan = load(root, "retired")
    require(isinstance(plan, dict) and set(plan) == {"schema", "products"} and
            type(plan["schema"]) is int and plan["schema"] == 1 and isinstance(plan["products"], dict),
            "Invalid retirement schema")
    require(all(isinstance(reason, str) and reason.strip() for reason in plan["products"].values()),
            "Retired products require a review reason")
    return plan["products"]


def compare(old, new, retired=None):
    """Changes to identity are blocked. Balance changes require a separate new campaign."""
    require(old["schema"] == new["schema"] == SCHEMA, "Unsupported snapshot schema")
    require(old["name"] == new["name"] and old["fresh"] and new["fresh"], "Package identity or save policy changed")
    for group, names in old["ids"].items():
        missing = set(names) - set(new["ids"].get(group, []))
        require(not missing, f"Migration required for {group}: {sorted(missing)}")
    for key, binding in old["bindings"].items():
        require(new["bindings"].get(key) == binding, f"Migration required for {key}")
    retired = retired or {}
    allowed = {k for k in old["recipes"] if k.startswith("tsm_") and k != "tsm_metalcrate"}
    require(set(retired) <= allowed, "Only previously approved TSM products may be retired")
    removed = old["recipes"].keys() - new["recipes"].keys()
    require(removed == set(retired), "Removed conversions must exactly match the retirement plan")
    for key, products in old["stations"].items():
        require(set(products) - removed <= set(new["stations"].get(key, [])),
                f"Conversion moved from {key} without migration")
    old_version = tuple(map(int, old["version"].split(".")))
    new_version = tuple(map(int, new["version"].split(".")))
    require(new_version >= old_version, "Downgrade requires a matching backup")
    require(new_version != old_version or new["digest"] == old["digest"],
            "Package changed without a version change")
    return {
        "from": old["version"], "to": new["version"], "requires_fresh_save": True,
        "added": {k: sorted(set(v) - set(old["ids"].get(k, []))) for k, v in new["ids"].items()},
        "retired": retired,
        "changed_recipes": sorted(k for k, v in old["recipes"].items()
                                  if k not in removed and new["recipes"].get(k) != v),
        "changed_research": sorted(k for k, v in old["research"].items() if new["research"].get(k) != v),
    }


def current_snapshot(package):
    files = {p.relative_to(package).as_posix(): p.read_bytes() for p in package.rglob("*") if p.is_file()}
    return snapshot(files)


def check_compatibility(package):
    """Build hook. Run after manifest, room and generated file validation."""
    target = current_snapshot(package)
    retired = retirement_plan(package.parent) if target["version"] != BASE else {}
    return compare(baseline(package.parent), target, retired)
