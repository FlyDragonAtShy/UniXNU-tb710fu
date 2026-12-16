"""Check the opt-in model change without using a device's private ADT."""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from adt_desktop_identity import energy_mode_compatibility
from adt_set_defaults import enc_node


class EnergyModelTest(unittest.TestCase):
    def setUp(self):
        self.root = [("name", b"device-tree\0"), ("model", b"TB710FU\0"),
                     ("compatible", b"TB710FU\0qcom,pineapple\0")]
        self.children = [
            ([("name", b"product\0"), ("unique-model", b"TB710FU\0")], []),
            ([("name", b"arm-io\0")], [([("name", b"intc\0"),
                                        ("compatible", b"arm,gic-v3\0")], [])]),
        ]

    def test_only_root_model_changes(self):
        original = enc_node((self.root, self.children))
        result = energy_mode_compatibility(original)
        self.root[1] = ("model", b"Mac14,6\0")
        self.assertEqual(result, enc_node((self.root, self.children)))
        self.assertEqual(len(result), len(original))
        with self.assertRaises(ValueError):
            energy_mode_compatibility(result)

    def test_reject_ambiguous_root_or_product(self):
        for root, children in [
            (self.root + [self.root[1]], self.children),
            (self.root, self.children[1:]),
            (self.root, self.children + [self.children[0]]),
            (self.root, [([("name", b"product\0"), ("unique-model", b"other\0")], [])]),
        ]:
            with self.subTest(root=root, children=children), self.assertRaises(ValueError):
                energy_mode_compatibility(enc_node((root, children)))


if __name__ == "__main__":
    unittest.main()
