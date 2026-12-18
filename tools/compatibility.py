"""HH-14. Versioned save-facing identifiers, recipe bindings and upgrade checks."""
import gzip
import io
import json
from hashlib import sha256
from xml.etree import ElementTree as ET

if __package__:
    from .model import ROOT, load, require
else:
    from model import ROOT, load, require

SCHEMA = 1
BASE = "0.4.0"
# Pin the reviewed full snapshot and each subsequent delta independently of regeneration.
RELEASES = {
    BASE: "2045e8737eab73d88903b3a8716cf2ad34e99868cd890fc5080c1cc159b135d4",
    "0.5.0": "313fea6a021af5e9b839bcff7433c5e4a74c96844744de59811014f1ef419578",
    "0.6.0": "59e56d4b9ef69daf29246651300bf0a6af945a8590d16428d4f5f4b583b40e8e",
}
LATEST = next(reversed(RELEASES))


def _pinned(root, version):
    path = root / "data" / ("compatibility_" + version.replace(".", "") + ".json")
    raw = path.read_bytes().replace(b"\r\n", b"\n")
    require(sha256(raw).hexdigest() == RELEASES[version], f"Unreviewed compatibility baseline {version}")
    data = json.loads(raw)
    require(data["schema"] == SCHEMA and data["version"] == version, "Unsupported compatibility baseline")
    return data


def baseline(root=ROOT, version=BASE):
    """Replay reviewed additions, retirements and conversion changes on a fresh copy."""
    require(version in RELEASES, "Unknown source version")
    data = _pinned(root, BASE)
    if version == BASE:
        return data
    for release in list(RELEASES)[1:]:
        delta = _pinned(root, release)
        require(delta["base"] == data["version"], "Broken compatibility baseline chain")
        for key in ("version", "source", "dlc", "game", "digest"):
            data[key] = delta[key]
        for kind, keys in delta["ids"].items():
            data["ids"][kind] = sorted(data["ids"].get(kind, []) + keys)
        for key in delta["retired"]:
            del data["recipes"][key], data["native"][key]
        for station, outputs in data["stations"].items():
            data["stations"][station] = sorted(set(outputs) - set(delta["retired"]))
        for group in ("bindings", "stations", "research"):
            data[group].update(delta[group])
        for key, (fingerprint, token) in delta["recipes"].items():
            data["recipes"][key], data["native"][key] = fingerprint, token
        if release == version:
            break
    require(data["native"].keys() == data["recipes"].keys() and
            len(set(data["native"].values())) == len(data["recipes"]), "Invalid native conversion baseline")
    return data


def package_digest(files):
    """Ignore ZIP metadata, file ordering and XML checkout line endings."""
    hashes = {}
    for key, raw in files.items():
        if key.endswith((".xml", ".cs")):
            raw = raw.replace(b"\r\n", b"\n")
        hashes[key] = sha256(raw).hexdigest()
    return sha256(json.dumps(hashes, sort_keys=True).encode()).hexdigest()


def signature(node):
    # Structural fingerprint for change detection only. It is NOT a DLC switch ID.
    def shape(n):
        return n.tag, sorted(n.attrib.items()), [shape(child) for child in n]
    return sha256(json.dumps(shape(node)).encode()).hexdigest()


def _module_bindings(module, files, bindings):
    """A numeric entity ID is local to a module. Keep the historical manufacturing-room keys."""
    key = module.attrib["identifier"]
    path = module.get("modulefile", "")
    require(path.startswith("%ModDir%/") and path[9:] in files, f"Missing local module for {key}")
    bindings["module:" + key] = {
        "path": path[9:],
        "category": module.get("category"),
        "research": sorted(node.attrib["identifier"] for node in module.findall("RequiredResearch")),
    }
    prefix = "room:" if key == "tsmhh_manufacturing_module" else f"room:{key}:"
    with gzip.GzipFile(fileobj=io.BytesIO(files[path[9:]])) as room:
        body = room.read(4_194_305)
    require(len(body) <= 4_194_304, "Oversized room")
    for node in ET.fromstring(body).findall("Item"):
        if node.get("identifier", "").startswith("tsmhh_"):
            anchor = prefix + node.attrib["ID"]
            require(anchor not in bindings, f"Duplicate room anchor {anchor}")
            bindings[anchor] = node.attrib["identifier"]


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
        if entry.tag == "OutpostModule" and path.lower().endswith(".sub"):
            # Binary registrations are read once via the purchasable module table.
            require(path[9:] in files, "Missing registered room")
            continue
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
                if entry.tag == "PurchasableOutpostModules":
                    _module_bindings(node, files, bindings)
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


def added_modules(old, new):
    result = {}
    for key in new["ids"].get("PurchasableOutpostModules", []):
        if key in old["ids"].get("PurchasableOutpostModules", []):
            continue
        prefix = f"room:{key}:"
        anchors = {k[len(prefix):]: v for k, v in new["bindings"].items() if k.startswith(prefix)}
        result[key] = dict(new["bindings"]["module:" + key], anchors=anchors)
    return result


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
        "added_modules": added_modules(old, new),
        "retired": retired,
        "changed_recipes": sorted(k for k, v in old["recipes"].items()
                                  if k not in removed and new["recipes"].get(k) != v),
        "changed_research": sorted(k for k, v in old["research"].items() if new["research"].get(k) != v),
    }


def current_snapshot(package):
    files = {p.relative_to(package).as_posix(): p.read_bytes() for p in package.rglob("*") if p.is_file()}
    return snapshot(files)


def check_compatibility(package, source_version=LATEST):
    """Build hook. Check all prior releases even if only one comparison is requested."""
    target = current_snapshot(package)
    retired = retirement_plan(package.parent)
    reports = {}
    for version in RELEASES:
        old = baseline(package.parent, version)
        # Historical removals are absent from later releases. Check the full plan against BASE.
        relevant = retired if version == BASE else {k: v for k, v in retired.items() if k in old["recipes"]}
        reports[version] = compare(old, target, relevant)
    require(source_version in reports, "Unknown source version")
    return reports[source_version]
