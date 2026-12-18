#!/usr/bin/env python3
"""Print transport metadata from a Klipper dictionary or public raw app image."""
import hashlib
import json
from pathlib import Path
import re
import sys
import zlib


def identify(data):
    try:
        exact = json.loads(data)
        if isinstance(exact, dict) and {"config", "commands"} <= exact.keys():
            return 0, exact
    except (ValueError, UnicodeError):
        pass
    for match in re.finditer(rb"\x78[\x01\x5e\x9c\xda]", data):
        try:
            stream = zlib.decompressobj()
            raw = stream.decompress(data[match.start():], 1 << 20)
            if not stream.eof or not raw.startswith(b"{"):
                continue
            info = json.loads(raw)
            if isinstance(info, dict) and {"config", "commands"} <= info.keys():
                return match.start(), info
        except (ValueError, UnicodeError, zlib.error):
            continue
    raise ValueError("no Klipper identify dictionary found")


def main(args):
    if not args:
        raise SystemExit("usage: inspect-dictionary.py IMAGE_OR_DICT [...]")
    for name in args:
        data = Path(name).read_bytes()
        offset, info = identify(data)
        constants = info["config"]
        prefixes = ("config_cs1237 ", "cs1237_attach_load_cell_probe ",
                    "load_cell_probe_home ", "config_prtouch_",
                    "config_transparent ", "transparent_send ")
        print(f"{name}: sha256={hashlib.sha256(data).hexdigest()}")
        print(json.dumps({
            "dictionary_offset": hex(offset),
            "constants": {key: constants.get(key) for key in (
                "MCU", "CLOCK_FREQ", "SERIAL_BAUD", "RESERVE_PINS_serial",
                "INITIAL_PINS", "ADC_MAX")},
            "relevant_commands": sorted(key for key in info["commands"]
                                        if key.startswith(prefixes)),
        }, indent=2))


if __name__ == "__main__":
    main(sys.argv[1:])
