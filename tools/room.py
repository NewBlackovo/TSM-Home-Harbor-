"""Generate the purchasable manufacturing room and its research-gated inserts."""
from copy import deepcopy
from xml.etree import ElementTree as ET

if __package__:
    from .depot import CAPACITY, DEPOT_PATH, DEPOT_SLOT, DEPOT_SWAP, LOCKERS, UPGRADES, storage_groups
    from .facilities import read_modules, render_modules
    from .model import ROOT
else:
    from depot import CAPACITY, DEPOT_PATH, DEPOT_SLOT, DEPOT_SWAP, LOCKERS, UPGRADES, storage_groups
    from facilities import read_modules, render_modules
    from model import ROOT

ROOM_PATH = "Map/TSMHH_ManufacturingRoom.sub"
ROOM_FILES = (ROOM_PATH, DEPOT_PATH)
MODULE = "tsmhh_manufacturing_module"
RECEIVER = "tsmhh_room_receiving"
SLOT = "tsmhh_room_slot"
# Keep both dimensions even. Item.Replace rounds half-pixel centers and drifts
# horizontally on the previous 87 x 187 footprint. Keep the original floor line.
SLOT_RECT = (-192, 103, 86, 186)
DESK = "tsmhh_room_research"
SWAP = "tsmhh_room_swap"
LABELS = {
    "modulecategory.tsmhh_depot": ("加工仓储", "Processing and storage"),
    "tsmhh.module.depot": ("TSM 加工仓储舱", "TSM Processing Depot"),
    "tsmhh.module.depot.description": (
        "自带基础加工台、双加工位、三座分类柜。料包另备。门外预留 1140 × 304 空地，避开邻舱。",
        "Materials bench, two processing bays and three lockers. Supply lots separately. Leave 1140 × 304 clear beyond the door."),
    "tsmhh.label.forming": ("基础加工", "Materials"),
    "tsmhh.label.auxa": ("加工甲", "Bay A"),
    "tsmhh.label.auxb": ("加工乙", "Bay B"),
    **{"tsmhh.label." + key: names[:2] for key, names in LOCKERS.items()},
    "modulecategory.tsmhh_manufacturing": ("军工", "Military industry"),
    "tsmhh.module.manufacturing": ("TSM 军事制造间", "TSM Manufacturing Room"),
    "tsmhh.module.manufacturing.description": (
        "含备料收货柜、基础研究席、通用安装位和 TSM 手动设备。门外预留 1140 × 304 空地，避开邻舱。",
        "Supply locker, basic research, one bay and manual TSM equipment. Leave 1140 × 304 clear beyond the door."),
    "tsmhh.label.research": ("科研", "Research"),
    "tsmhh.label.receiving": ("备料收货", "Supply"),
    "tsmhh.label.bay": ("工位", "Bay"),
    "tsmhh.recipe.bulklot": ("军需料包（批量）", "Supply lots (bulk)"),
}


def cabinet(items, texts, key, names, descriptions, color, tags):
    texts["entityname." + key] = names
    texts["entitydescription." + key] = descriptions
    item = ET.SubElement(items, "Item", identifier=key, category="Misc", scale="0.5",
                         pickdistance="150", tags=tags, spritecolor=color)
    ET.SubElement(item, "Sprite", texture="Content/Items/Containers/containers.png",
                  sourcerect="1,1,175,374", depth="0.84", origin="0.5,0.5")
    return item


def mount(item, price, family=SWAP, empty=SLOT):
    width, height = SLOT_RECT[2:]
    item.find("Sprite").set("sourcerect", f"1,1,{width*2},{height*2}")
    swap = ET.SubElement(item, "SwappableItem", price=str(price), canbebought=str(bool(price)).lower(),
                         swapidentifier=family, origin=f"{width},{height}", blockedsubmarinetypes="Player")
    if price:
        swap.set("replacementonuninstall", empty)


def render_room(items, lines, recipes, texts, root=ROOT):
    texts.update(LABELS)
    modules = render_modules(read_modules(root), texts)
    for line in ("forming", *UPGRADES):
        key = "technologydescription.tsmhh_" + line
        cn, en = texts[key]
        if line == "forming":
            texts[key] = (cn + "另解锁加工仓储舱，随舱配备基础加工台。",
                          en + " Unlocks the processing depot with a built-in materials bench.")
        else:
            texts[key] = (cn + "也可安装到仓储舱的任一加工位。",
                          en + " Also fits either processing bay in the depot.")

    room = ET.Element("Items")
    stations = {i.get("identifier"): i.find("WorkstationComponent") for i in items}
    receiver = cabinet(room, texts, RECEIVER, ("备料收货柜", "Supply locker"), (
        "20 格固定柜。派一名居民，每步选单份或批量 4 份。每份用 2 钢和 1 塑料。换装保留库存，留空格收货。",
        "20-slot locker. Assign one resident. Choose 1 or 4 lots per step at 2 steel and 1 plastic each. Leave space for goods. Contents stay during swaps."),
        "156,203,165,255", "locker,container,outpostengcab,workstation")
    container = ET.SubElement(receiver, "ItemContainer", capacity="20", slotsperrow="5",
                              canbeselected="true", hideitems="true", autofill="false",
                              msg="ItemMsgInteractSelect")
    ET.SubElement(container, "GuiFrame", relativesize="0.32,0.45", anchor="Center", style="ItemUI")
    allowed = ["tsmhh_supplylot"] + [key for line in lines for key in line["products"]]
    ET.SubElement(container, "Containable", items=",".join(allowed))
    prep = deepcopy(stations["tsmhh_packingbench"])
    generator = prep.find("ResourceGenerator")
    for recipe in list(generator):
        if recipe.find("ProducedItem").get("item") != "tsmhh_supplylot":
            generator.remove(recipe)
    # Keep single-lot production available for small orders. Use the same ledger
    # and unit cost for bulk orders, with one conversion per tick across both.
    bulk = deepcopy(generator[0])
    for source in bulk.findall("ConsumedItem"):
        source.set("amount", str(4 * int(source.get("amount"))))
    bulk.find("ProducedItem").attrib.update(Amount="4", DisplayNameTag="tsmhh.recipe.bulklot")
    generator.append(bulk)
    receiver.append(prep)

    groups = storage_groups(lines, recipes)
    descriptions = {
        "parts": ("军需料包与加工部件", "supply lots and intermediate parts"),
        "ammo": ("供弹、投掷与舰载补给", "ammunition, throwables and naval supplies"),
        "gear": ("被装、配件、武器和其他成品", "gear, accessories, weapons and other finished goods"),
    }
    for group, (cn, en, color) in LOCKERS.items():
        locker = cabinet(room, texts, "tsmhh_depot_" + group, (cn + "储物柜", en + " locker"),
                         (f"{CAPACITY} 格固定柜，收纳{descriptions[group][0]}。换装时保留物资。",
                          f"Fixed {CAPACITY}-slot storage for {descriptions[group][1]}. Contents stay during refits."),
                         color, "locker,container,outpostengcab")
        storage = deepcopy(container)
        storage.set("capacity", str(CAPACITY))
        storage.find("Containable").set("items", ",".join(groups[group]))
        locker.append(storage)

    empty = cabinet(room, texts, SLOT, ("军工安装位", "Production bay"), (
        "在站点管理中安装一台已研究的专业工位。拆下工位后恢复空位。",
        "Install one researched station in outpost management. Removing it restores the empty bay."),
        "166,171,182,255", "tsmhh_bay")
    mount(empty, 0)
    dock = cabinet(room, texts, DEPOT_SLOT, ("加工安装位", "Processing bay"), (
        "可装精密加工台或复合装配台。换装前请先解除派工。",
        "Fit a precision or composite station. Unassign staff before refitting."),
        "171,189,207,255", "tsmhh_depot_bay")
    mount(dock, 0, DEPOT_SWAP, DEPOT_SLOT)
    swaps = ET.Element("OutpostSwappableInfos")
    for line in lines:
        tech = "tsmhh_" + line["key"]
        key = tech + "_insert"
        cn, en = line["bench"]
        color = items.find(f"Item[@identifier='{tech}_bench']").get("spritecolor")
        description = texts["entitydescription." + tech + "_bench"]
        prompt = ("换装前先解除派工。" + description[0], "Unassign before refitting. " + description[1])
        variants = [(key, SWAP, SLOT, "tsmhh_bay", "舱内", "bay")]
        if line["key"] in UPGRADES:
            variants.append(("tsmhh_depot_" + line["key"], DEPOT_SWAP, DEPOT_SLOT,
                             "tsmhh_depot_bay", "仓储舱", "depot"))
        for part, family, base, tag, prefix, suffix in variants:
            insert = cabinet(room, texts, part, (prefix + cn, en + f" ({suffix})"),
                             prompt, color, "workstation," + tag)
            mount(insert, line["cost"], family, base)
            insert.append(deepcopy(stations[tech + "_bench"]))
            ET.SubElement(swaps, "OutpostSwappableInfo", SwappableItem=part, RequiredTechnology=tech)

    desk = cabinet(room, texts, DESK, ("基础研究席", "Basic research desk"), (
        "派一名居民进行基础研究。进阶课题仍需原生进阶设施。",
        "Assign one resident to basic research. Advanced research still needs the original facility."),
        "130,184,218,255", "workstation")
    station = ET.SubElement(desk, "WorkstationComponent", JobTitle="dwellerjob.researcher",
                            MaxAssignedNPCs="1", IndicatorColor="130,184,218,255", MenuOrder=str(6 + len(lines)))
    research = ET.SubElement(station, "ResourceGenerator", unlockresearchtiers="basic")
    ET.SubElement(research, "ProducedResource", identifier="researchpoints", amount="1", interval="1")
    return {"Map/Modules.xml": modules, "Map/SwappableInfos.xml": swaps, "Map/RoomItems.xml": room}
