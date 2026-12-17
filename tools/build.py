"""Check the expansion independently of the game and build a reproducible ZIP."""
import hashlib
import re
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
FILES = {
    "Items.xml": "Item",
    "Catalog.xml": "OutpostCatalog",
    "Texts/English.xml": "Text",
    "Texts/SimplifiedChinese.xml": "Text",
}
DOCS = {
    "README", "AGENTS", "PROJECT_STATUS", "HANDOFF", "CHANGELOG",
    "docs/README", "docs/PROJECT_DESIGN", "docs/ARCHITECTURE",
    "docs/NATIVE_CAPABILITIES", "docs/LORE_REFERENCE", "docs/BALANCE",
    "docs/DECISIONS", "docs/ASSET_REQUIREMENTS", "docs/ROADMAP",
    "docs/SAVE_COMPATIBILITY", "docs/TEST_PLAN", "docs/TEST_REPORT",
}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def validate(package):
    expected = set(FILES) | {"filelist.xml"}
    files = {p.relative_to(package).as_posix() for p in package.rglob("*") if p.is_file()}
    require(files == expected, f"Package inventory mismatch: {files ^ expected}")
    roots = {}
    for path in sorted(files):
        source = package / path
        require(source.resolve() == package.resolve() / path, f"Unexpected link: {path}")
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
            and dlc.get("identifier") == "homeandharbor" and dlc.get("SteamAppIds") == "3714450"
            and all(n.get("isoptional") == "False" for n in (tsm, dlc)), "Dependency mismatch")
    require(group[0].tag == "Conditional" and group[0].attrib ==
            {"dependencies": "tsm,homeandharbor", "operator": "And"}, "Expected AND gate")
    require(len(group) == len(FILES) + 1 and
            {n.get("file"): n.tag for n in group[1:]} == {"%ModDir%/" + k: v for k, v in FILES.items()},
            "Unexpected registration")

    items = roots["Items.xml"]
    catalogs = roots["Catalog.xml"]
    require(items.tag == "Items" and [i.tag for i in items] == ["Item", "Item"] and
            [i.get("identifier") for i in items] == ["tsmhh_dispatch", "tsmhh_packingbench"],
            "Unexpected item definition")
    require(catalogs.tag == "OutpostCatalogs" and len(catalogs) == 1 and
            catalogs[0].tag == "OutpostCatalog" and
            catalogs[0].get("identifier") == catalogs[0].get("CatalogItemIdentifier") ==
            items[0].get("identifier"), "Catalog binding mismatch")
    entry, = items[0].findall("ItemCatalog/Category/CatalogItem")
    require(catalogs[0].get("RequiresOutpostManagement") == "true" and
            catalogs[0].get("RequiredTechnologyIdentifier") ==
            entry.find("RequiredResearch").get("identifier") == "engineering" and
            entry.get("identifier") == items[1].get("identifier"), "Research gate mismatch")
    require(entry.get("cost") == "650" and entry.get("maxperoutpost") == "2" and
            [(n.get("item"), n.get("amount")) for n in entry.findall("ResourceCost")] ==
            [("steel", "3"), ("fpgacircuit", "1")], "Construction budget changed")
    station, = items[1].findall("WorkstationComponent")
    generator, = station.findall("ResourceGenerator")
    recipe, = generator
    require(station.get("MaxAssignedNPCs") == generator.get("MaximumRecipesPerTick") == "1"
            and recipe.tag == "ConvertItem" and recipe.attrib ==
            {"resource": "goods_mining", "OutputResource": "workstation_goods",
             "EnabledByDefault": "false"}, "Invalid conversion controls")
    require([(n.tag, n.get("item"), n.get("amount", n.get("Amount"))) for n in recipe] == [
        ("ConsumedItem", "steel", "2"), ("ConsumedItem", "plastic", "1"),
        ("ProducedItem", "tsm_metalcrate", "1")], "Invalid batch")
    keys = {f"{prefix}.{i.get('identifier')}" for i in items
            for prefix in ("entityname", "entitydescription")} | {"tsmhh_dispatch.tooltip"}
    require({catalogs[0].get("DisplayName"), catalogs[0].get("ToolTip")} <= keys, "Missing UI text")
    for file, language in [("English", "English"), ("SimplifiedChinese", "Simplified Chinese")]:
        texts = roots[f"Texts/{file}.xml"]
        require(texts.get("language") == language and len(texts) == len(keys) and
                {n.tag for n in texts if (n.text or "").strip()} == keys, f"Check {language}")
    return version


def check_docs(root, version):
    pages = {p.resolve() for p in [*root.glob("*.md"), *(root / "docs").rglob("*.md")]}
    required = {(root / (name + ".md")).resolve() for name in DOCS}
    require(required <= pages, f"Missing documentation: {required - pages}")
    links = {}
    for page in pages:
        body = page.read_text(encoding="utf-8")
        require(body.startswith("# ") and len(body.strip()) >= 100, f"Empty page: {page}")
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
        for filename in sorted([*FILES, "filelist.xml"]):
            info = ZipInfo("TSMHomeHarbor/" + filename)
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, (package / filename).read_bytes().replace(b"\r\n", b"\n"))
    digest = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix(".zip.sha256").write_bytes(f"{digest}  {output.name}\n".encode())
    return output


if __name__ == "__main__":
    print(build())
