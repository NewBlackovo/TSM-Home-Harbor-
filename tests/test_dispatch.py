"""HH-13. Contract extensions and failure cases independent of a local game."""
import json
import unittest
from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET

from tools.check_install import check_dlc_version
from tools.dispatch import EVENT, orders, render_dispatch
from tools.generate import generated_files
from tools.industry import ROOT


class DispatchTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / "data").mkdir()
        self.first = orders()[0]

    def render(self, *queue):
        data = json.dumps({"schema": 1, "orders": queue})
        (self.root / "data/orders.json").write_text(data, encoding="utf-8")
        return render_dispatch(self.root)

    def test_only_owned_campaign_outposts(self):
        root = ET.fromstring(render_dispatch()["Dispatch.xml"])
        scope, = root.findall("EventSet")
        self.assertEqual(scope.get("locationtype"), "playeroutpost")
        self.assertEqual(scope.get("leveltype"), "outpost")
        self.assertTrue(all(scope.get(k) == "true" for k in ("campaign", "additive", "selectalways")))
        self.assertEqual(scope.find("ScriptedEvent").get("identifier"), EVENT)
        event = root.find("EventPrefabs/ScriptedEvent")
        self.assertEqual(event.get("identifier"), EVENT)
        self.assertIsNotNone(event.find("WaitForPlayerOwnedOutpostAction"))
        self.assertEqual(event.find("TagAction").get("criteria"), "player")

    def test_one_carrier_rechecked_and_only_selected_items_debited(self):
        root = ET.fromstring(render_dispatch()["Dispatch.xml"])
        ready, confirm = root.iter("CheckItemAction")
        offer = root.find("EventPrefabs/ScriptedEvent/ConversationAction")
        self.assertEqual(offer.get("targettag"), ready.get("applytagtotarget"))
        self.assertEqual(confirm.get("targettag"), offer.get("targettag"))
        success = confirm.find("Success")
        self.assertEqual([x.tag for x in success],
                         ["RemoveItemAction", "SetDataAction", "MoneyAction", "ConversationAction"])
        debit = success[0]
        self.assertEqual(confirm.get("applytagtoitem"), debit.get("targettag"))
        for node in (ready, confirm, debit):
            self.assertEqual(node.get("amount"), "2")
            self.assertEqual(node.get("itemidentifiers"), "tsmhh_supplylot")
        self.assertEqual(success[2].attrib, {"amount": "320"})
        for action in ("RemoveItemAction", "MoneyAction"):
            self.assertEqual(len(list(root.iter(action))), 1)

    def test_decline_shortage_expiry_and_replay(self):
        event = ET.fromstring(render_dispatch()["Dispatch.xml"]).find("EventPrefabs/ScriptedEvent")
        gate = event[0]
        self.assertEqual(gate.get("condition"), "gt 0")
        self.assertEqual(gate.find("Success/GoTo").get("name"), event[-1].get("name"))
        self.assertEqual(event.find("CheckItemAction/Failure/GoTo").get("name"), event.find("Label").get("name"))
        self.assertEqual(event.find("SetDataAction").get("value"), "1")
        self.assertLess(list(event).index(event.find("SetDataAction")), list(event).index(event.find("ConversationAction")))
        offer = event.find("ConversationAction")
        accept, decline = offer.findall("Option")
        self.assertEqual(decline.find("SetDataAction").get("value"), "2")
        self.assertEqual(accept.find("CheckItemAction/Success/SetDataAction").get("value"), "3")
        self.assertEqual(accept.find("CheckItemAction/Failure/SetDataAction").get("value"), "4")
        self.assertEqual({n.get("identifier") for n in event.iter("SetDataAction")}, {gate.get("identifier")})

    def test_second_order_has_independent_state_and_no_same_visit_fallthrough(self):
        more = dict(self.first, key="second", reward=480, quantity=3)
        files = self.render(self.first, more)
        event = ET.fromstring(files["Dispatch.xml"]).find("EventPrefabs/ScriptedEvent")
        gates = event.findall("CheckDataAction")
        self.assertEqual([n.get("identifier") for n in gates], ["tsmhh_reserve_state", "tsmhh_second_state"])
        names = [x.get("name") for x in event.iter("Label")]
        self.assertEqual(len(set(names)), len(names))
        self.assertEqual(set(names), {x.get("name") for x in event.iter("GoTo")})
        nxt = list(event).index(gates[1])
        self.assertEqual(gates[0].find("Success/GoTo").get("name"), event[nxt-1].get("name"))
        self.assertEqual(event[nxt-2].tag, "GoTo")
        self.assertEqual(event[nxt-2].get("name"), event[-1].get("name"))
        self.assertEqual([n.get("amount") for n in event.iter("MoneyAction")], ["320", "480"])
        keys = {n.get("text") for n in event.iter() if "text" in n.attrib}
        for path, data in files.items():
            if path.startswith("Texts/"):
                labels = ET.fromstring(data)
                self.assertEqual({n.tag for n in labels if n.text}, keys)
                self.assertEqual(len(labels), 10)
                self.assertIn("480", labels.findtext("tsmhh.order.second.offer"))

    def test_reject_unsafe_inputs(self):
        for change in ({"item": "tsm_metalcrate"}, {"reward": -1}, {"reward": True},
                       {"quantity": 2**31}, {"quantity": 0}, {"quantity": 1.5}, {"key": "../escape"},
                       {"brief": {"zh": "a"}}, {"lua": "unexpected"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.render(dict(self.first, **change))
        for queue in ([], [self.first, deepcopy(self.first)]):
            with self.assertRaises(ValueError):
                self.render(*queue)

    def test_packaged_data_matches_both_generators(self):
        for path, data in generated_files().items():
            self.assertEqual((ROOT / "package" / path).read_bytes().replace(b"\r\n", b"\n"), data)

    def test_dlc_target_must_match(self):
        game = ET.Element("ContentPackage", gameversion="1.15.40.0")
        check_dlc_version(game, game)
        for attrs in ({}, {"gameversion": "1.15.33.2"}):
            with self.assertRaisesRegex(ValueError, "DLC targets game"):
                check_dlc_version(game, ET.Element("ContentPackage", **attrs))
