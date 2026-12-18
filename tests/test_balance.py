"""Small synthetic balance cases. No upstream files needed."""
import unittest
from xml.etree import ElementTree as ET

from tools.check_balance import audit


class BalanceTests(unittest.TestCase):
    def test_recovery_uses_amount_and_duplicate_outputs(self):
        items = {
            "part": ET.fromstring('<Item><Price baseprice="42"/></Item>'),
            "gear": ET.fromstring('<Item><Deconstruct><Item identifier="part" amount="2"/>'
                                  '<Item identifier="part" mincondition="0.9"/>'
                                  '<RequiredItem identifier="tool"/></Deconstruct></Item>')
        }
        with self.assertRaisesRegex(ValueError, "Review lot price"):
            audit(items, {"gear": 1}, 101)
        self.assertEqual(audit(items, {"gear": 2}, 101), (0, 1))

    def test_market_price_from_parent(self):
        items = {
            "variant": ET.fromstring('<Item VariantOf="base"/>'),
            "base": ET.fromstring('<Item><Price BasePrice="202"/></Item>')
        }
        with self.assertRaisesRegex(ValueError, "Review lot price"):
            audit(items, {"variant": 1}, 101)
        self.assertEqual(audit(items, {"variant": 2}, 101), (1, 0))

    def test_missing_recovery_price_fails_closed(self):
        items = {"gear": ET.fromstring('<Item><Deconstruct><Item identifier="part"/></Deconstruct></Item>'),
                 "part": ET.fromstring('<Item/>')}
        with self.assertRaisesRegex(ValueError, "Unpriced input"):
            audit(items, {"gear": 1}, 101)
