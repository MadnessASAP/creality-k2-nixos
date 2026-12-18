# SPDX-License-Identifier: GPL-3.0-only
from pathlib import Path
from types import SimpleNamespace
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from host.k2_cfs_bus import CFSBus, frame, select_reply


class FakeServo:
    def __init__(self, replies=()):
        self.printer = SimpleNamespace(command_error=ValueError)
        self.ready = False
        self.sent = []
        self.replies = list(replies)

    def shared_xfer(self, wire, match, timeout, cap):
        self.sent.append(wire)
        return match(self.replies.pop(0)) if self.replies else None

    def _pause(self, seconds):
        pass


class CFSBusTests(unittest.TestCase):
    def test_filters_echo_crc_address_and_opcode(self):
        tx = frame(1, b"\xff\x0a")
        expected = frame(1, b"\x30\x0a\x01\x02\x03\x04")
        bad = expected[:-1] + bytes([expected[-1] ^ 1])
        wire = tx + bad + frame(0x81, b"\x00\x0a") + frame(1, b"\x00\x08")
        self.assertIsNone(select_reply(wire + expected[:-1], tx, (1,)))
        self.assertEqual(select_reply(wire + expected, tx, (1,)), expected)

    def test_requires_commissioning_and_servo_readiness(self):
        servo = FakeServo()
        for active, ready in [(False, False), (False, True), (True, False)]:
            servo.ready = ready
            bus = CFSBus(servo, 1, active)
            with self.assertRaises(ValueError):
                bus.xfer(1, [0xff, 4, 1, 2])
        self.assertFalse(servo.sent)
        servo.ready = True
        CFSBus(servo, 1, True).xfer(1, [0xff, 4, 1, 2])
        self.assertEqual(len(servo.sent), 1)

    def test_cold_discovery_assignment_and_identity_readback(self):
        uid = bytes(range(1, 13))
        device = b"\1\0" + uid
        servo = FakeServo([b"", frame(0xfe, b"\0\xa1" + device), b"",
                           frame(1, b"\0\xa2" + device)])
        servo.ready = True
        bus = CFSBus(servo, 1, False)
        self.assertTrue(bus.address_cfs())
        self.assertEqual(bus.cfs_found_uniid, uid)
        self.assertEqual(servo.sent[2], frame(0xfe, b"\0\xa0\1" + uid))
        self.assertEqual([msg[1] for msg in servo.sent], [1, 0xfe, 0xfe, 1])

    def test_loader_is_not_started_and_foreign_identity_is_rejected(self):
        uid = b"x" * 12
        servo = FakeServo([frame(1, b"\0\xa2\1\1" + uid)])
        self.assertFalse(CFSBus(servo, 1, False).address_cfs())
        self.assertEqual(len(servo.sent), 1)
        servo = FakeServo([b"", frame(0xfe, b"\0\xa1\1\0" + uid),
                           b"", frame(1, b"\0\xa2\1\0" + b"y" * 12)])
        servo.ready = True
        self.assertFalse(CFSBus(servo, 1, False).address_cfs())
