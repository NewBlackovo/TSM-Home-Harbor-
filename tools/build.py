"""Check the expansion independently of the game and build a reproducible ZIP."""
import hashlib
import re
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile, ZipInfo

if __package__:
    from .generate import generated_files
    from .facilities import construction_table
    from .production import condition, index_bytes
    from .compatibility import check_compatibility
    from .check_room import validate_room
    from .room import ROOM_FILES
    from .industry import load, product_guide, require, summary
else:
    from generate import generated_files
    from facilities import construction_table
    from production import condition, index_bytes
    from compatibility import check_compatibility
    from check_room import validate_room
    from room import ROOM_FILES
    from industry import load, product_guide, require, summary

ROOT = Path(__file__).resolve().parents[1]
FILES = {
    "Dispatch.xml": "RandomEvents",
    "Texts/DispatchEnglish.xml": "Text",
    "Texts/DispatchSimplifiedChinese.xml": "Text",
    "Map/RoomItems.xml": "Item",
    "Map/SwappableInfos.xml": "OutpostSwappableInfo",
    "Map/Modules.xml": "PurchasableOutpostModules",
    "Items.xml": "Item",
    "Technologies.xml": "Technology",
    "TechnologyTree.xml": "TechnologyTree",
    "Catalog.xml": "OutpostCatalog",
    "Texts/English.xml": "Text",
    "Texts/SimplifiedChinese.xml": "Text",
}
# LuaCs discovers its own RunConfig and C# sources outside FileGroup.
SCRIPTS = {"CSharp/RunConfig.xml", "CSharp/Client/HarborMenu.cs", "CSharp/Shared/DutyKeys.cs",
           "CSharp/Shared/Operations.cs", "CSharp/Shared/CampaignFreight.cs", "CSharp/Shared/Freight.cs"}
DOCS = {
    "docs/OPERATIONS",
    "README", "AGENTS", "PROJECT_STATUS", "HANDOFF", "CHANGELOG",
    "docs/README", "docs/PROJECT_DESIGN", "docs/ARCHITECTURE",
    "docs/NATIVE_CAPABILITIES", "docs/LORE_REFERENCE", "docs/BALANCE",
    "docs/DECISIONS", "docs/ASSET_REQUIREMENTS", "docs/ROADMAP",
    "docs/FACILITIES", "docs/PRODUCTS", "docs/PRODUCTION_TESTS", "docs/DISPATCH", "docs/STATION", "docs/PERSISTENCE",
    "docs/MANUFACTURING_ROOM", "docs/INDUSTRY", "docs/SAVE_COMPATIBILITY", "docs/TEST_PLAN", "docs/TEST_REPORT",
}


def validate(package):
    expected = set(FILES) | {"filelist.xml", *ROOM_FILES, *SCRIPTS}
    files = {p.relative_to(package).as_posix() for p in package.rglob("*") if p.is_file()}
    require(files == expected, f"Package inventory mismatch: {files ^ expected}")
    roots = {}
    for path in sorted(files):
        source = package / path
        require(source.resolve() == package.resolve() / path, f"Unexpected link: {path}")
        if path in SCRIPTS:
            if path.endswith(".cs"):
                require("namespace TsmHarbor" in source.read_text(encoding="utf-8"), "Invalid code module")
            else:
                config = ET.parse(source).getroot()
                require(config.tag == "RunConfig" and [(n.tag, n.text) for n in config] ==
                        [("Server", "Standard"), ("Client", "Standard")], "Unexpected LuaCs permissions")
            continue
        if path in ROOM_FILES:
            continue
        root = roots[path] = ET.parse(source).getroot()
        for node in root.iter():
            require(node.tag.lower() not in {"override", "technologyrecipeunlock", "fabricate",
                                             "price", "itemextensions", "statuseffect"},
                    f"Forbidden element {node.tag} in {path}")
    manifest = roots["filelist.xml"]
    version = manifest.get("modversion", "")
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version), "Invalid mod version")
    require(manifest.get("requiresfreshsave") == "True", "Only new campaigns supported")
    require([n.tag for n in manifest] == ["Dependency", "Dependency", "FileGroup"],
            "All content must be in the conditional group")
    tsm, dlc, group = manifest
    require(tsm.get("identifier") == "tsm" and tsm.get("ids") == "2852411866"
            and dlc.get("identifier") == "homeandharbor" and dlc.get("order") == "Above" and dlc.get("SteamAppIds") == "3714450"
            and all(n.get("isoptional") == "False" for n in (tsm, dlc)), "Dependency mismatch")
    require(group[0].tag == "Conditional" and group[0].attrib ==
            {"dependencies": "tsm,homeandharbor", "operator": "And"}, "Expected AND gate")
    # PlacedModule resolves the saved submarine by name on the next outpost visit.
    registrations = {**FILES, **{p: "OutpostModule" for p in ROOM_FILES}}
    require(len(group) == len(registrations) + 1 and
            {n.get("file"): n.tag for n in group[1:]} == {"%ModDir%/" + k: v for k, v in registrations.items()},
            "Unexpected registration")

    items = roots["Items.xml"]
    stored = package.parent / "data/production_index.json"
    require(stored.read_bytes().replace(b"\r\n", b"\n") == index_bytes(package.parent),
            "Stale production index. Run python tools/generate.py")
    plan = load(package.parent, "production_index")
    count = len(plan["lines"])
    parts = {key for key, recipe in plan["recipes"].items() if recipe["kind"] == "part"}
    catalogs = roots["Catalog.xml"]
    ids = [i.get("identifier") for i in items]
    require(items.tag == "Items" and all(i.tag == "Item" and i.get("identifier", "").startswith("tsmhh_")
            for i in items) and len(ids) == len(set(ids)) == count + 3 + len(parts) and parts <= set(ids),
            "Unexpected item definition")
    lot = items.find("Item[@identifier='tsmhh_supplylot']")
    require(lot is not None and not any(n.tag.lower() == "itemcontainer" for n in lot.iter()),
            "Unsafe order cargo")
    require(catalogs.tag == "OutpostCatalogs" and len(catalogs) == 1 and
            catalogs[0].tag == "OutpostCatalog" and
            catalogs[0].get("identifier") == catalogs[0].get("CatalogItemIdentifier") ==
            ids[0] == "tsmhh_dispatch", "Catalog binding mismatch")
    require(catalogs[0].get("RequiresOutpostManagement") == "true" and
            catalogs[0].get("RequiredTechnologyIdentifier") == "engineering", "Research gate mismatch")

    nodes = {n.get("identifier"): n for n in roots["Technologies.xml"]}
    tree = roots["TechnologyTree.xml"]
    positions = [(i, tier.get("identifier"), str(r)) for tier in tree.findall("Tier")
                 for r, row in enumerate(tier.findall("Row")) for i in row.get("prefabs").split(",")]
    require(tree.get("identifier") == "tsmhh_industry" and len(positions) == len(nodes) == count and
            set(positions) == {(i, n.get("tier"), n.get("row")) for i, n in nodes.items()},
            "Research layout mismatch")
    entries = items.findall("Item/ItemCatalog/Category/CatalogItem")
    gates = {n.get("identifier"): n.find("RequiredResearch").get("identifier") for n in entries}
    require(len(entries) == count + 1 and gates == {"tsmhh_packingbench": "engineering",
            **{k + "_bench": k for k in nodes}}, "Research gate mismatch")
    for key, tech in nodes.items():
        unlock = tech.find("Unlock/Replace")
        require(unlock.get("value") == "entityname." + key + "_bench", "Unlock text mismatch")

    stations = {i.get("identifier"): i.find("WorkstationComponent") for i in items
                if i.find("WorkstationComponent") is not None}
    require(set(stations) == set(gates), "Missing workstation")
    for key, station in stations.items():
        generator, = station.findall("ResourceGenerator")
        require(station.get("MaxAssignedNPCs") == generator.get("MaximumRecipesPerTick") == "1"
                and len(generator) > 0, "Invalid conversion controls")
        for recipe in generator:
            require(recipe.tag == "ConvertItem" and recipe.get("EnabledByDefault") == "false"
                    and recipe.get("OutputResource") == "workstation_goods", "Invalid conversion controls")
            if key != "tsmhh_packingbench":
                product = recipe.find("ProducedItem").get("item")
                expected = plan["recipes"].get(product)
                require(expected and key == "tsmhh_" + expected["line"] + "_bench"
                        and recipe.get("resource") == "workstation_goods"
                        and [n.tag for n in recipe] ==
                        ["Requirement"] + ["ConsumedItem"] * len(expected["inputs"]) + ["ProducedItem"]
                        and recipe[0].attrib == {"item": product, "condition": condition(expected)}
                        and recipe[-1].get("Amount") == str(expected["amount"])
                        and [n.attrib for n in recipe[1:-1]] ==
                        [{"item": item, "amount": str(n)} for item, n in expected["inputs"].items()],
                        "Invalid stock limit or output")
    packing = stations["tsmhh_packingbench"].find("ResourceGenerator")
    require(len(packing) == 2, "Wrong supply options")
    supply, crate = packing
    require(supply.get("resource") == "goods_mining" and
            [(n.tag, n.get("item"), n.get("amount", n.get("Amount"))) for n in supply] == [
                ("ConsumedItem", "steel", "2"), ("ConsumedItem", "plastic", "1"),
                ("ProducedItem", "tsmhh_supplylot", "1")], "Invalid batch")
    require(crate.get("resource") == "workstation_goods" and
            [(n.tag, n.get("item"), n.get("condition", n.get("amount", n.get("Amount")))) for n in crate] == [
                ("Requirement", "tsm_metalcrate", "eq 0"),
                ("ConsumedItem", "tsmhh_supplylot", "2"),
                ("ProducedItem", "tsm_metalcrate", "1")], "Invalid batch or stock limit for crate")

    keys = {f"{prefix}.{i}" for i in ids for prefix in ("entityname", "entitydescription")}
    keys.update(validate_room(package, roots, nodes))
    keys.update(f"{prefix}.{i}" for i in nodes for prefix in ("technologyname", "technologydescription"))
    keys.update("technologycategory." + c.get("identifier") for c in tree.findall("Category"))
    keys.update(["tsmhh_dispatch.tooltip", tree.get("identifier")])
    require({catalogs[0].get("DisplayName"), catalogs[0].get("ToolTip")} <= keys, "Missing UI text")
    for file, language in [("English", "English"), ("SimplifiedChinese", "Simplified Chinese")]:
        texts = roots[f"Texts/{file}.xml"]
        require(texts.get("language") == language and len(texts) == len(keys) and
                {n.tag for n in texts if (n.text or "").strip()} == keys, f"Check {language}")
    for name, data in generated_files(package.parent).items():
        require((package / name).read_bytes().replace(b"\r\n", b"\n") == data,
                f"Stale generated file {name}. Run python tools/generate.py")
    check_compatibility(package)
    return version


def check_docs(root, version):
    pages = {p.resolve() for p in [*root.glob("*.md"), *(root / "docs").rglob("*.md")]}
    required = {(root / (name + ".md")).resolve() for name in DOCS}
    require(required <= pages, f"Missing documentation: {required - pages}")
    links = {}
    for page in pages:
        body = page.read_text(encoding="utf-8")
        require(body.startswith("# ") and len(body.strip()) >= 100, f"Empty page: {page}")
        if page.name == "FACILITIES.md":
            require(construction_table(root) in body, "Facility summary is out of date")
        if page.name == "INDUSTRY.md":
            require(summary(root) in body, "Industry summary is out of date")
        if page.name == "PRODUCTS.md":
            require(product_guide(root) == body, "Product guide is out of date")
        if page.name in {"PROJECT_STATUS.md", "HANDOFF.md", "CHANGELOG.md", "TEST_REPORT.md"}:
            require(re.search(r"(?<![\d.])" + re.escape(version) + r"(?![\d.])", body),
                    f"Missing package version in {page}")
        links[page] = set()
        for href in re.findall(r"\]\(([^)]+)\)", body):
            path = href.split("#")[0]
            if not path or path.startswith(("https://", "http://")):
                continue
            target = (page.parent / path).resolve()
            require(root.resolve() in target.parents and target.is_file(), f"{page}: broken link {href}")
            if target in pages:
                links[page].add(target)
    pending, visited = [(root / "README.md").resolve()], set()
    while pending:
        page = pending.pop()
        visited.add(page)
        pending.extend(links[page] - visited)
    require(pages == visited, f"Unreachable documentation: {pages - visited}")


def build(root=ROOT):
    package = root / "package"
    version = validate(package)
    check_docs(root, version)
    output = root / "dist" / f"TSMHomeHarbor-{version}.zip"
    output.parent.mkdir(exist_ok=True)
    with ZipFile(output, "w") as archive:
        for filename in sorted([*FILES, "filelist.xml", *ROOM_FILES, *SCRIPTS]):
            info = ZipInfo("TSMHomeHarbor/" + filename)
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            raw = (package / filename).read_bytes()
            archive.writestr(info, raw if filename in ROOM_FILES else raw.replace(b"\r\n", b"\n"))
    digest = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix(".zip.sha256").write_bytes(f"{digest}  {output.name}\n".encode())
    return output


if __name__ == "__main__":
    print(build())
