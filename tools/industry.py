"""Render the additive TSM research tab and native workstation definitions."""
import json
import re
from pathlib import Path
from xml.etree import ElementTree as ET
from xml.dom import minidom

if __package__:
    from .room import render_room
else:
    from room import render_room

ROOT = Path(__file__).resolve().parents[1]
PREFIX = "tsmhh_"
LOT = PREFIX + "supplylot"
GOODS = "workstation_goods"
COLUMNS = {
    "quartermaster": ("#92c9bd", "WorkCampMining1", "被装保障", "Quartermaster"),
    "industry": ("#e2ad72", "WorkCampMilitary2", "军械供应", "Armory"),
}
TIERS = {
    "basic": ("#ffbf00", "outpostmanagerworkstation"),
    "advanced": ("#b6ffdb", "op_researchterminal"),
}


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


def check_lines(lines, approved):
    seen, slots, outputs = set(), set(), set()
    for line in lines:
        key, column, tier, row = (line[k] for k in ("key", "category", "tier", "row"))
        require(re.fullmatch("[a-z]+", key) and key not in seen, "Duplicate or invalid station")
        require(tier in TIERS and column in COLUMNS and type(row) is int and row >= 0,
                "Unknown tier, column or row")
        require((tier, row, column) not in slots, "Overlapping technology nodes")
        slots.add((tier, row, column))
        needs = line["needs"]
        require(len(set(needs)) == len(needs) and set(needs) <= seen and
                bool(needs) == bool(seen), "Missing, cyclic or disconnected prerequisite")
        seen.add(key)
        require(all(type(n) is int and n > 0 for n in
                    [line["cost"], line["points"], line["fpga"], line["steel"]]), "Invalid cost")
        require(line["products"], "Empty workstation")
        for product, lots in line["products"].items():
            require(re.fullmatch("tsm_[a-z0-9_]+", product) and product not in outputs
                    and approved.get(product, {}).get("line") == key, "Unapproved or duplicate output")
            require(type(lots) is int and 1 <= lots <= 16, "Invalid lot count")
            outputs.add(product)
    require(outputs == set(approved) and seen == {"outfit", "armor", "accessories", "armory"},
            "Incomplete production coverage")
    for tier in TIERS:
        rows = {r for t, r, _ in slots if t == tier}
        require(rows and rows == set(range(len(rows))), "Empty tier or row")


def serialize(root):
    for node in root.iter():
        if node.text and not node.text.strip():
            node.text = None
        node.tail = None
    return minidom.parseString(ET.tostring(root, encoding="utf-8")).toprettyxml(
        indent="  ", encoding="utf-8")


def add_entry(category, item, tech, cost, steel, fpga):
    entry = ET.SubElement(category, "CatalogItem", identifier=item, cost=str(cost),
                          attachestofloor="true", maxperoutpost="2")
    ET.SubElement(entry, "RequiredResearch", identifier=tech)
    ET.SubElement(entry, "ResourceCost", item="steel", amount=str(steel))
    ET.SubElement(entry, "ResourceCost", item="fpgacircuit", amount=str(fpga))


def add_station(items, line, item_id, order):
    rgb = ",".join(str(v) for v in bytes.fromhex(line["color"][1:]))
    item = ET.SubElement(items, "Item", identifier=item_id, category="Misc", tags="workstation",
                         scale="0.5", isshootable="true", GrabWhenSelected="true",
                         spritecolor=rgb + ",255")
    x, y = line["sprite"]
    ET.SubElement(item, "Sprite", texture="Content/Items/Workstations/workstations.png",
                  sourcerect=f"{x},{y},416,336", depth="0.75", origin="0.5,0.5",
                  premultiplyalpha="false")
    station = ET.SubElement(item, "WorkstationComponent", OverridingJobIdentifier="mechanic",
                            JobTitle="dwellerjob.mechanic", MaxAssignedNPCs="1",
                            ResourceUIIdentifier="producedgoods", MenuOrder=str(order),
                            SkillIdentifier="mechanical", IndicatorColor=rgb + ",255")
    generator = ET.SubElement(station, "ResourceGenerator", MaximumRecipesPerTick="1")
    for product, lots in line["products"].items():
        # Requirements look at the INPUT resource. Both lot and product use the same ledger.
        recipe = ET.SubElement(generator, "ConvertItem", resource=GOODS, OutputResource=GOODS,
                               EnabledByDefault="false")
        ET.SubElement(recipe, "Requirement", item=product, condition="eq 0")
        ET.SubElement(recipe, "ConsumedItem", item=LOT, amount=str(lots))
        ET.SubElement(recipe, "ProducedItem", item=product, Amount="1")


def summary(root=ROOT):
    lines = load(root, "industry")
    names = {s["key"]: s["tech"][0] for s in lines}
    rows = ["| 课题 | 层级 | 前置课题 | 点数 | 工位 | 造价（马克 / 钢 / 电路） | 项目数 | 每件料包数 |",
            "|---|---|---|---:|---|---:|---:|---:|"]
    for line in lines:
        needs = "、".join(names[k] for k in line["needs"]) or "无"
        stage = {"basic": "基础", "advanced": "进阶"}[line["tier"]]
        amounts = list(line["products"].values())
        rows.append(f"| {line['tech'][0]} | {stage} | {needs} | {line['points']} | {line['bench'][0]} | "
                    f"{line['cost']} / {line['steel']} / {line['fpga']} | {len(amounts)} | "
                    f"{min(amounts)}–{max(amounts)} |")
    return "\n".join(rows)


def render(root=ROOT):
    lines = load(root, "industry")
    check_lines(lines, load(root, "approved")["products"])
    items = ET.parse(root / "data/base.xml").getroot()
    catalog = items.find("Item/ItemCatalog")
    support = ET.SubElement(catalog, "Category", identifier="devicesmaintenance")
    add_entry(support, PREFIX + "packingbench", "engineering", 650, 3, 1)
    tree = ET.Element("TechnologyTree", identifier="tsmhh_industry")
    techs = ET.Element("Technologies")
    texts = {
        "tsmhh_industry": ("TSM 军工", "TSM Industry"),
        "entityname.tsmhh_dispatch": ("TSM 军工目录", "TSM Industry Catalog"),
        "entitydescription.tsmhh_dispatch": ("安保分类建造专业工位，设备维护分类建造备料台。",
                                             "Specialist benches are in Security. Find the supply bench in maintenance."),
        "tsmhh_dispatch.tooltip": ("完成工程研究后打开。各工位的课题在 TSM 军工页。",
                                   "Requires Engineering. Research each bench on the TSM Industry tab."),
        "entityname.tsmhh_packingbench": ("军需备料台", "Supply bench"),
        "entitydescription.tsmhh_packingbench": ("派一名居民，选军需料包或空货运箱。每批消耗两份钢、一份塑料。",
                                                  "Assign one resident. Choose a supply lot or an empty cargo crate. Each costs two steel and one plastic."),
        "entityname.tsmhh_supplylot": ("军需料包", "Supply lot"),
        "entitydescription.tsmhh_supplylot": ("供各专业工位支取。留在生产站点，避免提前装船。",
                                               "Shared by specialist benches. Leave it at the producing outpost."),
    }
    for key, (color, portrait, cn, en) in COLUMNS.items():
        column = ET.SubElement(tree, "Category", identifier=PREFIX + key, color=color)
        ET.SubElement(column, "Portrait", texture=f"Content/Map/LocationPortraits/{portrait}.png",
                      origin="0.5,0", sourcerect="0,0,2160,1080", premultiplyalpha="false")
        texts["technologycategory." + PREFIX + key] = (cn, en)
    for tier, (color, station) in TIERS.items():
        level = ET.SubElement(tree, "Tier", identifier=tier, color=color, unlocktext="entityname." + station)
        group = [line for line in lines if line["tier"] == tier]
        for i in range(max(s["row"] for s in group) + 1):
            ET.SubElement(level, "Row", prefabs=",".join(PREFIX + s["key"] for s in group if s["row"] == i))
    for order, line in enumerate(lines, 6):
        key = PREFIX + line["key"]
        item_id = key + "_bench"
        tech = ET.SubElement(techs, "Technology", identifier=key, category=PREFIX + line["category"],
                             tier=line["tier"], row=str(line["row"]), cost=str(line["points"]))
        if line["needs"]:
            ET.SubElement(tech, "Prerequisite", identifiers=",".join(PREFIX + k for k in line["needs"]),
                          comparison="and")
        unlock = ET.SubElement(tech, "Unlock", tag="technologyunlock.catalogitem")
        ET.SubElement(unlock, "Replace", tag="[item]", value="entityname." + item_id)
        add_entry(catalog.find("Category"), item_id, key, line["cost"], line["steel"], line["fpga"])
        add_station(items, line, item_id, order)
        cn, en = line["bench"]
        n = len(line["products"])
        texts["technologyname." + key] = line["tech"]
        texts["technologydescription." + key] = (
            f"完成工程研究后，可在军工目录建造{cn}，也可在军事制造间安装。共 {n} 个项目。",
            f"With Engineering, build the {en.lower()} from the catalog or fit it in the manufacturing room. Includes {n} projects.")
        texts["entityname." + item_id] = line["bench"]
        texts["entitydescription." + item_id] = (
            "派一名居民并开启项目。全站共用军需料包，同款库存达到一件后暂停。",
            "Assign one resident and enable a project. Benches share supply lots. Production pauses at one in stock per item.")
    files = {"Items.xml": items, "TechnologyTree.xml": tree, "Technologies.xml": techs}
    files.update(render_room(items, lines, texts))
    for index, language in enumerate(("Simplified Chinese", "English")):
        strings = ET.Element("infotexts", language=language, translatedname=("中文(简体)", "English")[index])
        if not index:
            strings.set("nowhitespace", "true")
        for k, values in texts.items():
            require(len(values) == 2 and all(s.strip() for s in values), f"Missing translation for {k}")
            ET.SubElement(strings, k).text = values[index]
        files["Texts/" + language.replace(" ", "") + ".xml"] = strings
    return {path: serialize(xml) for path, xml in files.items()}


if __name__ == "__main__":
    for path, data in render().items():
        target = ROOT / "package" / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        print(path)
    print(summary())
