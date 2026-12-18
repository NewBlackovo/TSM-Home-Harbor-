"""Generate the purchasable manufacturing room and its research-gated inserts."""
from copy import deepcopy
from xml.etree import ElementTree as ET

ROOM_PATH = "Map/TSMHH_ManufacturingRoom.sub"
MODULE = "tsmhh_manufacturing_module"
RECEIVER = "tsmhh_room_receiving"
SLOT = "tsmhh_room_slot"
# Keep both dimensions even. Item.Replace rounds half-pixel centers and drifts
# horizontally on the previous 87 x 187 footprint. Keep the original floor line.
SLOT_RECT = (-192, 103, 86, 186)
DESK = "tsmhh_room_research"
SWAP = "tsmhh_room_swap"
LABELS = {
    "modulecategory.tsmhh_manufacturing": ("军工", "Military industry"),
    "tsmhh.module.manufacturing": ("TSM 军事制造间", "TSM Manufacturing Room"),
    "tsmhh.module.manufacturing.description": (
        "含备料收货柜、基础研究席和 TSM 手动设备。中部左槽可安装一台已研究的专业工位。",
        "Includes a supply locker, basic research desk and manual TSM equipment. Fit one researched station in the left bay."),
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


def mount(item, price):
    width, height = SLOT_RECT[2:]
    item.find("Sprite").set("sourcerect", f"1,1,{width*2},{height*2}")
    swap = ET.SubElement(item, "SwappableItem", price=str(price), canbebought=str(bool(price)).lower(),
                         swapidentifier=SWAP, origin=f"{width},{height}", blockedsubmarinetypes="Player")
    if price:
        swap.set("replacementonuninstall", SLOT)


def render_room(items, lines, texts):
    texts.update(LABELS)
    modules = ET.Element("PurchasableOutpostModules")
    module = ET.SubElement(modules, "PurchasableOutpostModule", identifier=MODULE,
                           category="tsmhh_manufacturing", name="tsmhh.module.manufacturing",
                           description="tsmhh.module.manufacturing.description", TimeStepsToBuild="2",
                           modulefile="%ModDir%/" + ROOM_PATH, price="2450", MaxCountPerCategory="1")
    for key, amount in (("constructionmaterials", "2"), ("fpgacircuit", "2"), ("steel", "3")):
        ET.SubElement(module, "ResourceCost", item=key, amount=amount)
    ET.SubElement(module, "RequiredResearch", identifier="engineering")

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

    empty = cabinet(room, texts, SLOT, ("军工安装位", "Production bay"), (
        "在站点管理中安装一台已研究的专业工位。拆下工位后恢复空位。",
        "Install one researched station in outpost management. Removing it restores the empty bay."),
        "166,171,182,255", "tsmhh_bay")
    mount(empty, 0)
    swaps = ET.Element("OutpostSwappableInfos")
    for line in lines:
        tech = "tsmhh_" + line["key"]
        key = tech + "_insert"
        cn, en = line["bench"]
        color = items.find(f"Item[@identifier='{tech}_bench']").get("spritecolor")
        insert = cabinet(room, texts, key, ("舱内" + cn, en + " (bay)"),
                         texts["entitydescription." + tech + "_bench"], color, "workstation,tsmhh_bay")
        mount(insert, line["cost"])
        insert.append(deepcopy(stations[tech + "_bench"]))
        ET.SubElement(swaps, "OutpostSwappableInfo", SwappableItem=key, RequiredTechnology=tech)

    desk = cabinet(room, texts, DESK, ("基础研究席", "Basic research desk"), (
        "派一名居民进行基础研究。进阶课题仍需原生进阶设施。",
        "Assign one resident to basic research. Advanced research still needs the original facility."),
        "130,184,218,255", "workstation")
    station = ET.SubElement(desk, "WorkstationComponent", JobTitle="dwellerjob.researcher",
                            MaxAssignedNPCs="1", IndicatorColor="130,184,218,255", MenuOrder=str(6 + len(lines)))
    research = ET.SubElement(station, "ResourceGenerator", unlockresearchtiers="basic")
    ET.SubElement(research, "ProducedResource", identifier="researchpoints", amount="1", interval="1")
    return {"Map/Modules.xml": modules, "Map/SwappableInfos.xml": swaps, "Map/RoomItems.xml": room}
