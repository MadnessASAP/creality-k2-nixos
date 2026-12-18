# SPDX-License-Identifier: GPL-3.0-only
import importlib.util
from pathlib import Path
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, call

source = Path(__file__).parents[1] / "host" / "k2_servo.py"
spec = importlib.util.spec_from_file_location("k2_servo", source)
servo = importlib.util.module_from_spec(spec)
spec.loader.exec_module(servo)


class CommandError(Exception):
    pass


class ServoTest(unittest.TestCase):
    def setUp(self):
        self.obj = servo.K2Servo.__new__(servo.K2Servo)
        self.endstop = Mock()
        self.endstop.query_endstop.return_value = False
        self.toolhead = Mock()
        self.objects = {
            "query_endstops": SimpleNamespace(
                endstops=[(self.endstop, "x"), (self.endstop, "y")]
            ),
            "toolhead": self.toolhead,
            "safe_z_home": SimpleNamespace(home_y_before_x=True),
        }
        self.obj.printer = SimpleNamespace(
            command_error=CommandError,
            lookup_object=self.objects.__getitem__,
            invoke_shutdown=Mock(),
        )
        self.obj.ready = True
        self.obj._assert_healthy = Mock()
        self.obj._set_mode = Mock()
        self.obj.previous_home = Mock()

    def request(self, params):
        return SimpleNamespace(
            get=params.get, error=CommandError,
            create_subcommand=lambda name, line, args: args,
        )

    def test_crc_and_reply(self):
        self.assertEqual(servo.crc8(b"123456789"), 0xf4)
        addr = 0x81
        req = servo.frame(addr, servo.READ_MODE)
        response = servo.frame(addr, b"\x00\x11\x02")
        self.assertIsNone(servo.reply(req, addr, servo.READ_MODE, 1))
        self.assertIsNone(servo.reply(response[:-1], addr, servo.READ_MODE, 1))
        damaged = response[:-1] + bytes((response[-1] ^ 3,))
        self.assertIsNone(servo.reply(damaged, addr, servo.READ_MODE, 1))
        self.assertIsNone(servo.reply(response, 0x82, servo.READ_MODE, 1))
        self.assertEqual(
            servo.reply(b"\xf7\xaa" + req + response, addr, servo.READ_MODE, 1),
            (0, b"\x02"),
        )

    def test_home_order_and_protection_restore(self):
        self.obj._home(self.request({}))
        self.assertEqual(self.obj.previous_home.call_args_list,
                         [call({"Y": "0"}), call({"X": "0"}), call({"Z": "0"})])
        self.assertEqual(self.obj._set_mode.call_args_list,
                         [call(("a", "b"), x) for x in (1, 2, 1, 2)])

    def test_block_uninitialized(self):
        self.obj.ready = False
        with self.assertRaisesRegex(CommandError, "protection unverified"):
            self.obj._home(self.request({"X": "0"}))
        self.obj.previous_home.assert_not_called()

    def test_triggered_endstop_blocks_move_but_restores_mode(self):
        self.endstop.query_endstop.return_value = True
        with self.assertRaisesRegex(CommandError, "stall signal"):
            self.obj._home(self.request({"Y": "0"}))
        self.obj.previous_home.assert_not_called()
        self.obj._set_mode.assert_called_with(("a", "b"), 2)

    def test_homing_error_restores_mode(self):
        self.obj.previous_home.side_effect = CommandError("forced move failure")
        with self.assertRaisesRegex(CommandError, "forced move failure"):
            self.obj._home(self.request({"X": "0"}))
        self.obj._set_mode.assert_called_with(("a", "b"), 2)

    def test_failed_restore_shuts_down(self):
        self.obj._set_mode.side_effect = [None, CommandError("no servo reply")]
        with self.assertLogs(level="ERROR"), self.assertRaisesRegex(CommandError, "no servo reply"):
            self.obj._home(self.request({"X": "0", "Z": "0"}))
        self.obj.previous_home.assert_called_once_with({"X": "0"})
        self.obj.printer.invoke_shutdown.assert_called_once()

    def test_wake_releases_both_and_validates_addresses(self):
        self.obj.main, self.obj.nozzle = object(), object()
        hold_main, release_main, hold_nozzle, release_nozzle = (
            Mock(), Mock(), Mock(), Mock()
        )
        hold_main.send.return_value = hold_nozzle.send.return_value = {"status": 0}
        self.obj.holds = {self.obj.main: (hold_main, release_main),
                          self.obj.nozzle: (hold_nozzle, release_nozzle)}
        self.obj._exchange = Mock()
        self.obj._pause = Mock()
        self.obj._query = Mock(side_effect=[
            (0, bytes((servo.ADDRS[name],))) for name in servo.ADDRS
        ])
        self.obj._wake()
        self.assertTrue(self.obj.addressed)
        self.assertFalse(self.obj.ready)
        self.assertEqual(self.obj._exchange.call_args_list,
                         [call("a", 0xff, servo.WAKE), call("e", 0xff, servo.WAKE)])
        for release in (release_main, release_nozzle):
            release.send.assert_called_once_with(retry=False)

    def test_partial_hold_failure_restores_both(self):
        self.obj.main, self.obj.nozzle = object(), object()
        hold_main, release_main, hold_nozzle, release_nozzle = (
            Mock(), Mock(), Mock(), Mock()
        )
        hold_main.send.return_value = {"status": 0}
        hold_nozzle.send.side_effect = CommandError("lost acknowledgement")
        self.obj.holds = {self.obj.main: (hold_main, release_main),
                          self.obj.nozzle: (hold_nozzle, release_nozzle)}
        self.obj._exchange = Mock()
        with self.assertRaisesRegex(CommandError, "lost acknowledgement"):
            self.obj._wake()
        self.assertFalse(self.obj.ready)
        self.obj._exchange.assert_not_called()
        for release in (release_main, release_nozzle):
            release.send.assert_called_once_with(retry=False)


if __name__ == "__main__":
    unittest.main()
