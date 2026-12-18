"""Compile one native, campaign-scoped requisition queue. No new runtime code."""
import re
from xml.etree import ElementTree as ET

if __package__:
    from .industry import ROOT, LOT, load, require, serialize
else:
    from industry import ROOT, LOT, load, require, serialize

# Keep cargo eligibility independent of the industrial production whitelist.
# Never accept containers: handing in a filled container could destroy personal gear.
CARGO = {LOT: ("军需料包", "supply lots")}
EVENT = "tsmhh_reserve_order"
SET = "tsmhh_reserve_dispatch"
END = "tsmhh_done"
OFFERED, DECLINED, PAID, SHORT = "1", "2", "3", "4"


def orders(root=ROOT):
    manifest = load(root, "orders")
    require(isinstance(manifest, dict) and set(manifest) == {"schema", "orders"}
            and type(manifest["schema"]) is int and manifest["schema"] == 1,
            "Unsupported dispatch schema")
    entries = manifest["orders"]
    require(isinstance(entries, list) and entries, "Empty dispatch queue")
    seen = set()
    for entry in entries:
        require(isinstance(entry, dict) and set(entry) == {"key", "item", "quantity", "reward", "brief"},
                "Invalid order fields")
        key = entry["key"]
        require(isinstance(key, str) and re.fullmatch("[a-z][a-z0-9_]*", key) and key not in seen,
                "Duplicate or invalid order key")
        seen.add(key)
        require(isinstance(entry["item"], str) and entry["item"] in CARGO, "Unsafe order cargo")
        require(all(type(entry[k]) is int and 0 < entry[k] <= 2**31 - 1 for k in ("quantity", "reward")),
                "Invalid order amount")
        brief = entry["brief"]
        require(isinstance(brief, dict) and set(brief) == {"zh", "en"}
                and all(isinstance(s, str) and s.strip() for s in brief.values()), "Missing order brief")
    return entries


def localized(entry):
    zh, en = CARGO[entry["item"]]
    n, pay = entry["quantity"], entry["reward"]
    prefix = "tsmhh.order." + entry["key"] + "."
    brief = entry["brief"]
    return {
        prefix + "offer": (
            f"军需调拨 · {brief['zh']}现在从你的随身物品交出 {n} 份{zh}，船队公账可收 {pay} 马克。本单只征集一次，中断或离站后失效。",
            f"Reserve requisition · {brief['en']} Hand over {n} {en} from your inventory for {pay} mk in the campaign bank? This one-time offer expires if interrupted or when you leave."),
        prefix + "accept": (f"交付 {n} 份{zh}", f"Hand over {n} {en}"),
        prefix + "decline": ("保留物资，拒绝调拨", "Keep the supplies and decline"),
        prefix + "paid": (f"已签收 {n} 份{zh}。{pay} 马克已转入船队公账。",
                          f"Received {n} {en}. The campaign bank received {pay} mk."),
        prefix + "short": (f"随身{zh}已不足 {n} 份。本单关闭，未扣货也未付款。",
                           f"You no longer have {n} {en}. Order closed without delivery or payment."),
    }


def append_order(event, entry, next_label):
    add = ET.SubElement
    key = "tsmhh_" + entry["key"]
    tag = "tsmhh.order." + entry["key"] + "."
    state = key + "_state"
    item = dict(itemidentifiers=entry["item"], amount=str(entry["quantity"]))
    carrier, delivery = key + "_carrier", key + "_delivery"
    dialog = dict(targettag=carrier, waitforinteraction="false")
    # Only the first open order can claim a carrier on a given visit.
    gate = add(event, "CheckDataAction", identifier=state, condition="gt 0")
    add(add(gate, "Success"), "GoTo", name=next_label)
    add(event, "WaitForPlayerOwnedOutpostAction", recheckperiod="2")
    add(event, "TagAction", criteria="player", tag=key + "_crew", ignoreincapacitatedcharacters="true")
    add(event, "Label", name=key + "_watch")
    add(event, "WaitAction", time="4")
    ready = add(event, "CheckItemAction", targettag=key + "_crew", recursive="true",
                applytagtotarget=carrier, **item)
    add(add(ready, "Failure"), "GoTo", name=key + "_watch")
    # Persist before opening the dialog so an interrupted offer expires on departure.
    add(event, "SetDataAction", identifier=state, value=OFFERED)
    offer = add(event, "ConversationAction", text=tag + "offer", endeventifinterrupted="true", **dialog)
    accept = add(offer, "Option", text=tag + "accept")
    check = add(accept, "CheckItemAction", recursive="true", targettag=carrier,
                applytagtoitem=delivery, **item)
    ok = add(check, "Success")
    add(ok, "RemoveItemAction", targettag=delivery, **item)
    add(ok, "SetDataAction", identifier=state, value=PAID)
    add(ok, "MoneyAction", amount=str(entry["reward"]))
    add(ok, "ConversationAction", text=tag + "paid", **dialog)
    short = add(check, "Failure")
    add(short, "SetDataAction", identifier=state, value=SHORT)
    add(short, "ConversationAction", text=tag + "short", **dialog)
    decline = add(offer, "Option", text=tag + "decline", endconversation="true")
    add(decline, "SetDataAction", identifier=state, value=DECLINED)
    if next_label != END:
        add(event, "GoTo", name=END)
        add(event, "Label", name=next_label)


def render_dispatch(root=ROOT):
    queue = orders(root)
    events = ET.Element("Randomevents")
    event = ET.SubElement(ET.SubElement(events, "EventPrefabs"), "ScriptedEvent", identifier=EVENT)
    texts = {}
    for i, entry in enumerate(queue):
        successor = "tsmhh_next_" + queue[i + 1]["key"] if i + 1 < len(queue) else END
        append_order(event, entry, successor)
        texts.update(localized(entry))
    ET.SubElement(event, "Label", name=END)
    scope = ET.SubElement(events, "EventSet", identifier=SET, campaign="true", leveltype="outpost",
                          locationtype="playeroutpost", minleveldifficulty="0", maxleveldifficulty="100",
                          additive="true", selectalways="true", chooserandom="false", allowatstart="true",
                          ignorecooldown="true", triggereventcooldown="false")
    ET.SubElement(scope, "ScriptedEvent", identifier=EVENT)
    files = {"Dispatch.xml": serialize(events)}
    for i, language in enumerate(("Simplified Chinese", "English")):
        labels = ET.Element("infotexts", language=language, translatedname=("中文(简体)", "English")[i])
        if not i:
            labels.set("nowhitespace", "true")
        for key, pair in texts.items():
            ET.SubElement(labels, key).text = pair[i]
        files["Texts/Dispatch" + language.replace(" ", "") + ".xml"] = serialize(labels)
    return files
