#!/usr/bin/env python3
"""Add the TB710FU desktop identity and empty SysCfg record to a boot ADT.

Origin-Commit: breezeczz/UniXNU-caihong@cc0a82ec2bb4796e007ac712348a45fdab13546a (scripts/pad_adt_identity.py)
"""

import argparse
import re
import struct
from pathlib import Path

from adt_set_defaults import enc_node
from check_adt_identity import name_of, read_nodes


SOC_NAME = b"Qualcomm Snapdragon 8 Gen 3\0"
EMPTY_SYSCFG = struct.pack("<6I", 0x53436667, 24, 24, 0x00020000, 0, 0)


def energy_mode_compatibility(blob: bytes) -> bytes:
    """Use the macOS 26C5035r three-mode compatibility profile on a desktop ADT.

    This changes hw.model system-wide. Keep the board's product, serial,
    compatible list, memory map and all child nodes byte-for-byte intact.
    """
    tree = read_nodes(blob)
    root, children = tree
    if enc_node(tree) != blob or [v for k, v in root if k == "model"] != [b"TB710FU\0"]:
        raise ValueError("Expected an unmodified TB710FU desktop model")
    product = [dict(props) for props, kids in children if name_of((props, kids)) == "product"]
    if len(product) != 1 or product[0].get("unique-model") != b"TB710FU\0":
        raise ValueError("Expected the TB710FU product identity")
    index = root.index(("model", b"TB710FU\0"))
    root[index] = ("model", b"Mac14,6\0")
    updated = enc_node(tree)
    if len(updated) != len(blob) or read_nodes(updated) != tree:
        raise ValueError("Compatibility ADT failed readback")
    return updated


def add_desktop_properties(blob: bytes, serial: str | None = None) -> bytes:
    if serial is not None and not re.fullmatch(r"[A-Z0-9]{8,16}", serial):
        raise ValueError("Expected the board serial as 8–16 uppercase ASCII letters or digits")

    tree = read_nodes(blob)
    if enc_node(tree) != blob:
        raise ValueError("Input ADT does not round-trip unchanged")
    root, children = tree
    if dict(root).get("model", b"").rstrip(b"\0") != b"TB710FU":
        raise ValueError("Input ADT must identify as TB710FU")

    for node_name, key, value in (
        ("product", "product-soc-name", SOC_NAME),
        ("chosen", "syscfg-v2-data", EMPTY_SYSCFG),
    ):
        matches = [child for child in children if name_of(child) == node_name]
        if len(matches) != 1:
            raise ValueError(f"Expected exactly one /{node_name} node")
        add_property(matches[0][0], key, value)

    if serial is not None:
        add_property(root, "serial-number", serial.encode("ascii") + b"\0")
    updated = enc_node(tree)
    if read_nodes(updated) != tree:
        raise ValueError("Updated ADT failed readback")
    return updated


def add_property(props, key: str, value: bytes) -> None:
    existing = [current for name, current in props if name == key]
    if existing == [value]:
        return
    if existing:
        raise ValueError(f"Input ADT contains conflicting {key}")
    props.append((key, value))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--adt", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--serial", help="Verified hardware serial for this tablet")
    parser.add_argument("--energy-mode-compat", action="store_true",
                        help="Change only an existing desktop ADT's system-wide model to Mac14,6")
    args = parser.parse_args()
    if args.energy_mode_compat and args.serial:
        parser.error("--energy-mode-compat requires an already prepared desktop ADT without --serial")
    blob = args.adt.read_bytes()
    updated = energy_mode_compatibility(blob) if args.energy_mode_compat else add_desktop_properties(blob, args.serial)
    args.out.write_bytes(updated)


if __name__ == "__main__":
    main()
