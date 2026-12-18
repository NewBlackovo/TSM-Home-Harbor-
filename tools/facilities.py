"""Construction terms shared by native XML, structural checks and the player guide."""
import re
from xml.etree import ElementTree as ET

if __package__:
    from .model import ROOT, load, require
else:
    from model import ROOT, load, require


def positive(n):
    return type(n) is int and 0 < n <= 2**31 - 1


def read_modules(root=ROOT):
    data = load(root, "facilities")
    require(set(data) == {"schema", "modules"} and type(data["schema"]) is int and data["schema"] == 1,
            "Unknown facility schema")
    records = data["modules"]
    require(isinstance(records, dict) and {"manufacturing", "depot"} <= records.keys(), "Missing facility")
    seen = set()
    for key, record in records.items():
        require(re.fullmatch("[a-z][a-z0-9_]*", key) and
                set(record) == {"file", "research", "limit", "duration", "price", "materials"},
                "Invalid module definition")
        path = record["file"]
        require(re.fullmatch(r"Map/TSMHH_[A-Za-z0-9_]+\.sub", path) and path.lower() not in seen,
                "Invalid or duplicate module path")
        seen.add(path.lower())
        require(re.fullmatch("[a-z][a-z0-9_]*", record["research"]), "Invalid module research")
        require(all(positive(record[k]) for k in ("price", "limit", "duration")), "Invalid construction terms")
        materials = record["materials"]
        require(isinstance(materials, dict) and materials and all(
            re.fullmatch("[a-z][a-z0-9_]*", item) and positive(n) for item, n in materials.items()),
            "Invalid construction materials")
    return records


def render_modules(records, labels):
    modules = ET.Element("PurchasableOutpostModules")
    for key, record in records.items():
        category = "tsmhh_" + key
        title = "tsmhh.module." + key
        description = title + ".description"
        require({"modulecategory." + category, title, description} <= labels.keys(), "Missing module texts")
        node = ET.SubElement(modules, "PurchasableOutpostModule", identifier=category + "_module",
                             category=category, name=title, description=description,
                             TimeStepsToBuild=str(record["duration"]), modulefile="%ModDir%/" + record["file"],
                             price=str(record["price"]), MaxCountPerCategory=str(record["limit"]))
        for item, amount in record["materials"].items():
            ET.SubElement(node, "ResourceCost", item=item, amount=str(amount))
        ET.SubElement(node, "RequiredResearch", identifier=record["research"])
    return modules


def construction_table(root=ROOT):
    """The two investment stages share the in-game prices and supply counts."""
    records = read_modules(root)
    stages = [
        ("manufacturing", "[军事制造间](MANUFACTURING_ROOM.md)", "工程",
         "备料收货柜、通用安装位、基础研究席、原有手动设备"),
        ("depot", "加工仓储舱", "通用备件加工", "基础加工台、两个空加工位、三座独立分类柜"),
    ]
    inputs = ("constructionmaterials", "fpgacircuit", "steel")
    rows = ["| 扩建项 | 研究门槛 | 马克 | 建材 / 电路 / 钢 | 世界步 | 交付时已有 |",
            "|---|---|---:|---:|---:|---|"]
    for key, label, gate, features in stages:
        entry = records[key]
        require(set(entry["materials"]) <= set(inputs), "New construction material needs a guide column")
        amounts = " / ".join(str(entry["materials"].get(k, 0)) for k in inputs)
        rows.append(f"| {label} | {gate} | {entry['price']:,} | {amounts} | {entry['duration']} | {features} |")
    amounts = " / ".join(str(sum(entry["materials"].get(k, 0) for entry in records.values())) for k in inputs)
    price = sum(v["price"] for v in records.values())
    duration = sum(v["duration"] for v in records.values())
    rows.append(f"| 两间合计 | 分别申请 | {price:,} | {amounts} | 分期共 {duration} | 合计 80 格固定收纳，不含其他原生容器 |")
    return "\n".join(rows)
