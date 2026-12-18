# SPDX-License-Identifier: GPL-3.0-only
import importlib.util
from pathlib import Path
import struct
import unittest

source = Path(__file__).parents[1] / "firmware" / "pack.py"
spec = importlib.util.spec_from_file_location("k2_pack", source)
pack = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pack)


class PackTest(unittest.TestCase):
    def image(self, target, size=1000):
        raw = bytearray(size)
        struct.pack_into("<II", raw, 0, pack.TARGETS[target][1], pack.APP + 0x251)
        raw[pack.HEAD:pack.HEAD+pack.WINDOW] = b"\xff" * pack.WINDOW
        return bytes(raw)

    def test_standard_crc_checks(self):
        self.assertEqual(pack.crc_hqx(b"123456789", 0), 0x31c3)

    def test_overwrite_only_and_validate_both_targets(self):
        for target in pack.TARGETS:
            # Prove the vendor's length field really is used as uint32.
            raw = self.image(target, 70000)
            result = pack.pack(raw, target, "123")
            self.assertEqual(raw[pack.HEAD + pack.SIZE:], result[pack.HEAD + pack.SIZE:])
            self.assertEqual(raw[:pack.HEAD], result[:pack.HEAD])
            self.assertEqual(pack.verify(result, target)[2], len(raw))

    def test_reject_wrong_target_and_dirty_header(self):
        raw = self.image("main")
        with self.assertRaisesRegex(ValueError, "wrong target"):
            pack.pack(raw, "nozzle", "001")
        packed = pack.pack(raw, "main", "001")
        with self.assertRaisesRegex(ValueError, "placeholder"):
            pack.pack(packed, "main", "001")
        with self.assertRaisesRegex(ValueError, "CRC"):
            pack.verify(packed[:-1] + b"\x55", "main")
        with self.assertRaisesRegex(ValueError, "three"):
            pack.pack(raw, "main", "1")


if __name__ == "__main__":
    unittest.main()
