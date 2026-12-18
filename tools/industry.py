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
    "logistics": ("#73cab5", "Colony2", "后勤与舰务", "Logistics"),
    "quartermaster": ("#92c9bd", "WorkCampMining1", "被装保障", "Quartermaster"),
    "industry": ("#e2ad72", "WorkCampMilitary2", "军械与光学", "Armory and optics"),
    "security": ("#e78876", "WorkCampMilitary", "安保勤务", "Security"),
    "ammunition": ("#a39fd8", "HabitationOutpost", "弹药勤务", "Ammunition"),
    "specialty": ("#d8b580", "WorkCampResearchFacility1", "专项补给", "Special supplies"),
}
CATALOG = {
    "security": ("安保", "Security"), "devicesmaintenance": ("设备维护", "Maintenance"),
    "storage": ("储存", "Storage"), "medical": ("医疗", "Medical")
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
    positions = {}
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
        position = (list(TIERS).index(tier), row)
        require(all(positions[k] < position for k in needs), "Non-ascending prerequisite")
        positions[key] = position
        require(line["catalog"] in CATALOG, "Invalid catalog section")
        require(re.fullmatch(r"#[0-9a-fA-F]{6}", line["color"]) and len(line["sprite"]) == 2
                and all(type(x) is int and x >= 0 for x in line["sprite"]), "Invalid station sprite")
        seen.add(key)
        require(all(type(n) is int and n > 0 for n in
                    [line["cost"], line["points"], line["fpga"], line["steel"]]), "Invalid cost")
        require(line["products"], "Empty workstation")
        for product, lots in line["products"].items():
            require(re.fullmatch("tsm_[a-z0-9_]+", product) and product not in outputs
                    and approved.get(product, {}).get("line") == key, "Unapproved or duplicate output")
            record = approved[product]
            require(record.get("source") in {"craft", "shop+craft"} and
                    re.fullmatch("[a-f0-9]{64}", record.get("signature", "")), "Incomplete source review")
            require(type(lots) is int and 1 <= lots <= 20, "Invalid lot count")
            outputs.add(product)
    require(outputs == set(approved) and {"outfit", "armor", "accessories", "armory"} <= seen
            and {c for _, _, c in slots} == set(COLUMNS),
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
    rows = ["| 课题 | 层级 | 前置课题 | 点数 | 工位 | 目录 | 造价（马克 / 钢 / 电路） | 项目数 | 每件料包数 |",
            "|---|---|---|---:|---|---|---:|---:|---:|"]
    for line in lines:
        needs = "、".join(names[k] for k in line["needs"]) or "无"
        stage = {"basic": "基础", "advanced": "进阶"}[line["tier"]]
        amounts = list(line["products"].values())
        rows.append(f"| {line['tech'][0]} | {stage} | {needs} | {line['points']} | {line['bench'][0]} | "
                    f"{CATALOG[line['catalog']][0]} | {line['cost']} / {line['steel']} / {line['fpga']} | {len(amounts)} | "
                    f"{min(amounts)}–{max(amounts)} |")
    return "\n".join(rows)


def product_guide(root=ROOT):
    """Public guide uses identifiers only. Resolve workshop names locally with guide.py."""
    lines = load(root, "industry")
    total = sum(len(line["products"]) for line in lines)
    rows = ["# 军工成品与单件消耗", "",
            f"共 {len(lines)} 个工位、{total} 种成品。查找原物品 ID 即可定位工位。"
            "每次只产一件，钢和塑料是制作料包的等价投入，不含建设成本。"
            "回到[科研路线与建设清单](INDUSTRY.md)。"]
    for line in lines:
        rows.extend(["", f"## {line['bench'][0]} · {line['tech'][0]}", "",
                     "| TSM 标识 | 料包 | 钢 | 塑料 |", "|---|---:|---:|---:|"])
        for item, lots in line["products"].items():
            rows.append(f"| `{item}` | {lots} | {2 * lots} | {lots} |")
    return "\n".join(rows) + "\n"


def render(root=ROOT):
    lines = load(root, "industry")
    check_lines(lines, load(root, "approved")["products"])
    items = ET.parse(root / "data/base.xml").getroot()
    catalog = items.find("Item/ItemCatalog")
    sections = {c.get("identifier"): c for c in catalog.findall("Category")}
    for section in CATALOG:
        if section not in sections:
            sections[section] = ET.SubElement(catalog, "Category", identifier=section)
    add_entry(sections["devicesmaintenance"], PREFIX + "packingbench", "engineering", 650, 3, 1)
    tree = ET.Element("TechnologyTree", identifier="tsmhh_industry")
    techs = ET.Element("Technologies")
    texts = {
        "tsmhh_industry": ("TSM 军工", "TSM Industry"),
        "entityname.tsmhh_dispatch": ("TSM 军工目录", "TSM Industry Catalog"),
        "entitydescription.tsmhh_dispatch": ("先在设备维护建备料台。各课题说明列出工位分类和料包用量。",
                                             "Start with the supply bench in Maintenance. Research descriptions list categories and lot costs."),
        "tsmhh_dispatch.tooltip": ("完成工程研究后打开。各工位的课题在 TSM 军工页。",
                                   "Requires Engineering. Research each bench on the TSM Industry tab."),
        "entityname.tsmhh_packingbench": ("军需备料台", "Supply bench"),
        "entitydescription.tsmhh_packingbench": ("派一名居民，用 2 钢和 1 塑料制 1 份料包。切换到空货运箱后每箱用 2 份料包，有箱即停。",
                                                  "Assign one resident. Make one lot with 2 steel and 1 plastic. Switch to empty crates for 2 lots each. Pauses if a crate is in stock."),
        "entityname.tsmhh_supplylot": ("军需料包", "Supply lot"),
        "entitydescription.tsmhh_supplylot": ("全站生产共用，每堆 16 份。高成本项目需两堆，请留在本站。",
                                               "Shared at this outpost. Stacks of 16. Keep two stacks on site for high-cost projects."),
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
        add_entry(sections[line["catalog"]], item_id, key, line["cost"], line["steel"], line["fpga"])
        add_station(items, line, item_id, order)
        cn, en = line["bench"]
        n = len(line["products"])
        lo, hi = min(line["products"].values()), max(line["products"].values())
        span = str(lo) if lo == hi else f"{lo}–{hi}"
        section, area = CATALOG[line["catalog"]]
        texts["technologyname." + key] = line["tech"]
        texts["technologydescription." + key] = (
            f"工程解锁后，在「{section}」建造{cn}或在制造间换装。共 {n} 项，每件消耗 {span} 份军需料包。",
            f"With Engineering, build the {en.lower()} in {area} or fit it in the manufacturing room. {n} projects, {span} supply lots per item.")
        texts["entityname." + item_id] = line["bench"]
        texts["entitydescription." + item_id] = (
            f"派一名居民并开启项目。每件需 {span} 份本站料包，同款在库时暂停。"
            + ("请预留两格存放料包。" if hi > 16 else ""),
            f"Assign one resident and enable a project. Uses {span} supply lots. Pauses while the item is in stock."
            + (" Reserve two slots for lots." if hi > 16 else ""))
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
    (ROOT / "docs/PRODUCTS.md").write_bytes(product_guide().encode("utf-8"))
    print(summary())
