"""Render the additive TSM research tab and native workstation definitions."""
import re
from copy import deepcopy
from xml.etree import ElementTree as ET

if __package__:
    from .model import ROOT, PREFIX, LOT, GOODS, load, require, unique, serialize
    from .production import production_index, plan_batch, condition
    from .room import render_room
    from .duties import roster
else:
    from model import ROOT, PREFIX, LOT, GOODS, load, require, unique, serialize
    from production import production_index, plan_batch, condition
    from room import render_room
    from duties import roster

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


def check_station(line):
    require(re.fullmatch("[a-z]+", line["key"]) and line["category"] in COLUMNS
            and line["tier"] in TIERS, "Invalid station metadata")
    require(all(isinstance(line[k], list) and len(line[k]) == 2
                and all(isinstance(s, str) and s.strip() for s in line[k])
                for k in ("tech", "bench")), "Invalid station label")
    require(line["catalog"] in CATALOG, "Invalid catalog section")
    require(re.fullmatch(r"#[0-9a-fA-F]{6}", line["color"]) and len(line["sprite"]) == 2
            and all(type(x) is int and x >= 0 for x in line["sprite"]), "Invalid station sprite")
    require(all(type(n) is int and n > 0 for n in
                [line["cost"], line["points"], line["fpga"], line["steel"]]), "Invalid cost")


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
        check_station(line)
        seen.add(key)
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


def add_entry(category, item, tech, cost, steel, fpga):
    entry = ET.SubElement(category, "CatalogItem", identifier=item, cost=str(cost),
                          attachestofloor="true", maxperoutpost="2")
    ET.SubElement(entry, "RequiredResearch", identifier=tech)
    ET.SubElement(entry, "ResourceCost", item="steel", amount=str(steel))
    ET.SubElement(entry, "ResourceCost", item="fpgacircuit", amount=str(fpga))


def add_station(items, line, item_id, order, recipes, duty):
    rgb = ",".join(str(v) for v in bytes.fromhex(line["color"][1:]))
    item = ET.SubElement(items, "Item", identifier=item_id, category="Misc", tags="workstation",
                         scale="0.5", isshootable="true", GrabWhenSelected="true",
                         spritecolor=rgb + ",255")
    x, y = line["sprite"]
    ET.SubElement(item, "Sprite", texture="Content/Items/Workstations/workstations.png",
                  sourcerect=f"{x},{y},416,336", depth="0.75", origin="0.5,0.5",
                  premultiplyalpha="false")
    station = ET.SubElement(item, "WorkstationComponent", MaxAssignedNPCs="1",
                            ResourceUIIdentifier="producedgoods", MenuOrder=str(order),
                            IndicatorColor=rgb + ",255", **duty)
    generator = ET.SubElement(station, "ResourceGenerator", MaximumRecipesPerTick="1")
    for product in line["products"]:
        spec = recipes[product]
        # Requirements look at the INPUT resource. Both lot and product use the same ledger.
        recipe = ET.SubElement(generator, "ConvertItem", resource=GOODS, OutputResource=GOODS,
                               EnabledByDefault="false")
        ET.SubElement(recipe, "Requirement", item=product, condition=condition(spec))
        for item, count in spec["inputs"].items():
            ET.SubElement(recipe, "ConsumedItem", item=item, amount=str(count))
        ET.SubElement(recipe, "ProducedItem", item=product, Amount=str(spec["amount"]))


def summary(root=ROOT):
    lines = production_index(root)["lines"]
    names = {s["key"]: s["tech"][0] for s in lines}
    rows = ["| 课题 | 层级 | 前置课题 | 点数 | 工位 | 目录 | 造价（马克 / 钢 / 电路） | 项目数 | 单件等价料包 |",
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
    index = production_index(root)
    lines, recipes = index["lines"], index["recipes"]
    names = {k: v["name"][0] for k, v in load(root, "processes")["parts"].items()}
    names[LOT] = "料包"
    total = sum(r["kind"] == "product" for r in recipes.values())
    rows = ["# 工序与投入清单", "",
            f"共 {len(lines)} 类工位、{total} 种成品、{len(recipes)-total} 种中间件。"
            "产量和用料均按一批列出。上限只约束自动补货，已有的物品不会被删除。",
            "", "首批从零库存起算，包含中间件整批生产的余量。备料用钢为料包数的两倍，塑料与料包数相同。"
            "后续可使用剩余部件。详见[操作指南](INDUSTRY.md)。"]
    for line in lines:
        rows.extend(["", f"## {line['bench'][0]} · {line['tech'][0]}", "",
                     "| 产物 | 一批直接投入 | 产量 | 库存上限 | 首批料包 | 单件等价料包 |",
                     "|---|---|---:|---:|---:|---:|"])
        for item, lots in line["products"].items():
            recipe = recipes[item]
            label = names.get(item, f"`{item}`")
            inputs = "、".join(names[k] + " × " + str(v) for k, v in recipe["inputs"].items())
            first, _ = plan_batch(index, item, recipe["amount"])
            rows.append(f"| {label} | {inputs} | {recipe['amount']} | {recipe['cap']} | {first} | {lots} |")
    return "\n".join(rows) + "\n"


def render(root=ROOT):
    check_lines(load(root, "industry"), load(root, "approved")["products"])
    for station in load(root, "processes")["stations"]:
        check_station(station)
        needs = station["needs"]
        require(needs and len(set(needs)) == len(needs), "Invalid processing prerequisites")
    index = production_index(root)
    lines, recipes = index["lines"], index["recipes"]
    parts = load(root, "processes")["parts"]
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
    lot = items.find(f"Item[@identifier='{LOT}']")
    names = {key: spec["name"] for key, spec in parts.items()}
    names[LOT] = ("料包", "supply lot")
    for key, spec in parts.items():
        part = deepcopy(lot)
        rgb = ",".join(str(v) for v in bytes.fromhex(spec["color"][1:])) + ",255"
        part.attrib.update(identifier=key, spritecolor=rgb, inventoryiconcolor=rgb)
        items.append(part)
        texts["entityname." + key] = names[key]
        source = next(x for x in lines if x["key"] == spec["line"])
        inputs = spec["inputs"]
        cn = "、".join(f"{names[k][0]} × {v}" for k, v in inputs.items())
        en = ", ".join(f"{v} × {names[k][1]}" for k, v in inputs.items())
        texts["entitydescription." + key] = (
            f"{source['bench'][0]}每批用{cn}，产出 {spec['amount']} 件，库存目标 {spec['cap']}。",
            f"{source['bench'][1]} uses {en} per batch. Output {spec['amount']}, stock target {spec['cap']}.")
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
    duties = roster(root, lines)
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
        duty, zh_job, en_job = duties[line["key"]]
        add_station(items, line, item_id, order, recipes, duty)
        cn, en = line["bench"]
        n = len(line["products"])
        lo, hi = min(line["products"].values()), max(line["products"].values())
        span = str(lo) if lo == hi else f"{lo}–{hi}"
        section, area = CATALOG[line["catalog"]]
        texts["technologyname." + key] = line["tech"]
        intermediate = [names[k] for k in line["products"] if k in names]
        req = sorted({k for p in line["products"] for k in recipes[p]["inputs"]})
        labels = intermediate or [names[k] for k in req]
        used = "、".join(x[0] for x in labels)
        used_en = ", ".join(x[1] for x in labels)
        batches = sorted({recipes[k]["amount"] for k in line["products"]})
        units = "/".join(map(str, batches))
        limits = sorted({recipes[k]["cap"] for k in line["products"]})
        target = "/".join(map(str, limits))
        texts["technologydescription." + key] = (
            f"在「{section}」建造{cn}或在制造间换装。共 {n} 项，每件折合 {span} 份料包。",
            f"Build the {en.lower()} in {area} or fit it in the manufacturing room. {n} projects, {span} lot equivalents per item.")
        texts["entityname." + item_id] = line["bench"]
        texts["entitydescription." + item_id] = (
            ("加工" if intermediate else "用料包括") + used + f"。{zh_job}岗，派一名居民，每批 {units} 件，库存目标 {target}，余量不足整批空位时暂停。",
            ("Makes " if intermediate else "Uses ") + used_en + f". {en_job} duty, one resident. Batch {units}, stock target {target}. Requires room in the target for a full batch.")
    files = {"Items.xml": items, "TechnologyTree.xml": tree, "Technologies.xml": techs}
    files.update(render_room(items, lines, recipes, texts, root))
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
