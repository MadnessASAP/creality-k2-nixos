# SPDX-License-Identifier: GPL-3.0-only
"""F021 closed-loop servo wake, protection and XY homing policy."""
import logging
import struct

import serial


# See K2-OpenKlipper docs/MOTOR-CONTROLLER.md for the captured protocol.
# Labels follow the step/dir GPIO groups, not the Cartesian homing axis.
ADDRS = {"a": 0x82, "b": 0x81, "e": 0x81}
WAKE = b"\x00\x0e\x01"
ADDR = b"\x00\x0e\x02"
FAULT = b"\x00\x0c\x0b"
CLEAR = b"\x00\x0c\x05"
READ_MODE = b"\x00\x11\x04"


def crc8(data):
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = ((crc << 1) ^ (7 if crc & 128 else 0)) & 255
    return crc


def frame(addr, payload):
    body = bytes((len(payload) + 1,)) + payload
    return bytes((0xf7, addr)) + body + bytes((crc8(body),))


def reply(raw, addr, request, size):
    # A transceiver may echo the request. Even equal-length request/response
    # pairs are checked against both the wire bytes and the expected payload.
    sent = frame(addr, request)
    for i, byte in enumerate(raw):
        if byte != 0xf7 or len(raw) < i + 6:
            continue
        end = i + 3 + raw[i + 2]
        data = raw[i:end]
        if (
            len(data) != 6 + size
            or raw[i + 1] != addr
            or data[4] != request[1]
            or data == sent
            or crc8(data[2:-1]) != data[-1]
        ):
            continue
        return data[3], data[5:-1]
    return None


class K2Servo:
    def __init__(self, config):
        self.printer = config.get_printer()
        self.reactor = self.printer.get_reactor()
        self.gcode = self.printer.lookup_object("gcode")
        self.main = self.printer.lookup_object("mcu")
        self.nozzle = self.printer.lookup_object("mcu nozzle_mcu")
        self.port = config.get("serial", "/dev/ttyS5")
        self.ser = None
        self.bus_mutex = self.reactor.mutex()
        self.token = 0
        self.addressed = False
        self.ready = False
        self.holds = {}
        self.previous_home = None
        if not config.has_section("safe_z_home"):
            raise config.error("[k2_servo] requires [safe_z_home]")
        self.main.register_config_callback(lambda: self._mcu_config(self.main))
        self.nozzle.add_config_cmd("k2_uart_enable", is_init=True)
        self.nozzle.register_config_callback(lambda: self._mcu_config(self.nozzle))
        self.printer.register_event_handler("klippy:connect", self._connect)
        self.printer.register_event_handler("klippy:disconnect", self._disconnect)
        self.printer.register_event_handler("klippy:shutdown", self._disconnect)
        for suffix in ("INIT", "STATUS", "CLEAR_FAULTS"):
            func = getattr(self, "cmd_" + suffix)
            self.gcode.register_command("K_SERVO_" + suffix, func)

    def _mcu_config(self, chip):
        queue = chip.alloc_command_queue()
        hold = chip.lookup_query_command(
            "k2_servo_hold timeout_ms=%hu", "k2_servo_hold_status status=%c",
            cq=queue, is_async=True,
        )
        release = chip.lookup_query_command(
            "k2_servo_release", "k2_servo_release_status status=%c",
            cq=queue, is_async=True,
        )
        self.holds[chip] = hold, release
        if chip is self.nozzle:
            self.e_xfer = chip.lookup_query_command(
                "k2_uart_exchange token=%u timeout_ms=%c data=%*s",
                "k2_uart_reply token=%u status=%c data=%.*s",
                cq=queue, is_async=True,
            )

    def _connect(self):
        self.previous_home = self.gcode.register_command("G28", None)
        if self.previous_home is None:
            raise self.printer.config_error("Cannot wrap native G28")
        self.gcode.register_command("G28", self._home)

    def _disconnect(self, *args):
        self.ready = self.addressed = False
        if self.ser is not None:
            self.ser.close()
            self.ser = None

    def get_status(self, eventtime):
        return {"addressed": self.addressed, "ready": self.ready}

    def _pause(self, seconds):
        self.reactor.pause(self.reactor.monotonic() + seconds)

    def shared_xfer(self, packet, match, timeout, max_frame=192):
        """Only ttyS5 owner. The lock spans write and fragmented reply."""
        self._require_live()
        with self.bus_mutex:
            try:
                if self.ser is None:
                    self.ser = serial.Serial(
                        self.port, 230400, timeout=0, write_timeout=0.05,
                        exclusive=True,
                    )
                port = self.ser
                port.reset_input_buffer()
                if port.write(packet) != len(packet):
                    raise OSError("short write")
                if match is None:
                    return None
                deadline = self.reactor.monotonic() + timeout
                raw = b""
                while self.reactor.monotonic() < deadline:
                    if self.ser is not port:
                        raise OSError("bus closed during exchange")
                    raw += port.read(128)
                    found = match(raw)
                    if found is not None:
                        return found
                    raw = raw[-max_frame:]
                    self._pause(0.002)
            except OSError as exc:
                raise self.printer.command_error("K2 shared UART: %s" % (exc,))
        return None

    def _xy_xfer(self, packet, addr, request, size):
        match = None if size is None else lambda raw: reply(raw, addr, request, size)
        return self.shared_xfer(packet, match, 0.12)

    def _exchange(self, name, addr, request, size=None):
        packet = frame(addr, request)
        if name != "e":
            return self._xy_xfer(packet, addr, request, size)
        self.token = (self.token + 1) & 0x7fffffff
        response = self.e_xfer.send([self.token, 40, packet], retry=False)
        status = response["status"]
        if self.token != response["token"] or status not in (0, 1):
            raise self.printer.command_error(
                "Invalid K2 E UART response (status %d)" % (status,)
            )
        if size is None or status == 1:
            return None
        return reply(bytes(response["data"]), addr, request, size)

    def _query(self, name, request, size):
        result = self._exchange(name, ADDRS[name], request, size)
        if result is None:
            raise self.printer.command_error(
                "No valid %s reply from K2 servo %s" % (request.hex(), name)
            )
        return result

    def _protection(self):
        reports = {}
        for name in ADDRS:
            status, payload = self._query(name, FAULT, 8)
            err, warn = struct.unpack("<II", payload)
            reports[name] = (status, err, warn)
        return reports

    def _assert_healthy(self):
        try:
            faults = self._protection()
            failed = [name for name, (status, err, _) in faults.items()
                      if (status & 2) or err]
            if failed:
                raise self.printer.command_error(
                    "K2 servo fault or error latch: %s" % (", ".join(failed),)
                )
        except self.printer.command_error:
            self.ready = False
            raise

    def _require_live(self):
        if self.main.is_fileoutput():
            raise self.printer.command_error("K2 servo I/O disabled in debugoutput")

    def _pulse_idle(self):
        self._require_live()
        # G-code mutex is held by callers. This process alone owns ttyS5.
        # Firmware independently checks EN and STEP.
        self.printer.lookup_object("toolhead").wait_moves()
        enable = self.printer.lookup_object("stepper_enable")
        if any(
            enable.lookup_enable(name).is_motor_enabled()
            for name in ("stepper_x", "stepper_y", "extruder")
        ):
            raise self.printer.command_error("Disable X/Y/E before servo wake or clear")

    def _wake(self):
        self.addressed = self.ready = False
        held = []
        try:
            for chip in (self.main, self.nozzle):
                hold, release = self.holds[chip]
                # Attempt release even if the acknowledgement is lost.
                held.append(release)
                if hold.send([3800], retry=False)["status"]:
                    raise self.printer.command_error(
                        "K2 wake latch refused: check pin modes, step and enable levels"
                    )
            self._exchange("a", 0xff, WAKE)
            self._exchange("e", 0xff, WAKE)
            self._pause(2.2)
        finally:
            errors = []
            for release in reversed(held):
                try:
                    release.send(retry=False)
                except self.printer.command_error as exc:
                    errors.append(str(exc))
            if errors:
                raise self.printer.command_error(
                    "K2 wake latch release unconfirmed: %s" % ("; ".join(errors),)
                )

        for name, addr in ADDRS.items():
            _, payload = self._query(name, ADDR, 1)
            if payload != bytes((addr,)):
                raise self.printer.command_error("Unexpected address for K2 servo " + name)
        self.addressed = True

    def _set_mode(self, names, mode):
        errors = []
        for name in names:
            try:
                # Do not accept an echoed write as proof. Read mode back.
                self._exchange(name, ADDRS[name], bytes((0, 0x11, mode)))
                status, data = self._query(name, READ_MODE, 1)
                if status & 2 or data != bytes((mode,)):
                    raise self.printer.command_error("mode readback mismatch")
            except self.printer.command_error as exc:
                errors.append("%s: %s" % (name, exc))
        if errors:
            self.ready = False
            raise self.printer.command_error("K2 servo mode %d: %s" % (
                mode, "; ".join(errors),
            ))

    def cmd_INIT(self, gcmd):
        """Wake all F021 servos with disabled motor outputs and verify status."""
        self._pulse_idle()
        self._wake()
        self._assert_healthy()
        self._set_mode(ADDRS, 2)
        self.ready = True
        gcmd.respond_info("K2 servos addressed and mode 2 verified")

    def cmd_STATUS(self, gcmd):
        """Read the K2 servo status, error and warning bitmaps."""
        self._require_live()
        for name, (status, err, warn) in self._protection().items():
            gcmd.respond_info("%s status=%02x errors=%08x warnings=%08x"
                              % (name, status, err, warn))

    def cmd_CLEAR_FAULTS(self, gcmd):
        """Explicitly clear latched servo faults, with the drivers disabled."""
        self._pulse_idle()
        if not self.addressed:
            raise gcmd.error("Run K_SERVO_INIT to address the servos first")
        self.ready = False
        for name, addr in ADDRS.items():
            for _ in range(2):
                self._exchange(name, addr, CLEAR)
        self._assert_healthy()
        self._set_mode(ADDRS, 2)
        self.ready = True

    def _check_stall_input(self, axis):
        toolhead = self.printer.lookup_object("toolhead")
        endstops = self.printer.lookup_object("query_endstops").endstops
        matched = [endstop for endstop, name in endstops
                   if name == axis.lower()]
        if len(matched) != 1 or matched[0].query_endstop(
            toolhead.get_last_move_time()
        ):
            raise self.printer.command_error(
                "K2 %s stall signal missing or already asserted" % (axis,)
            )

    def _home(self, gcmd):
        if not self.ready:
            raise gcmd.error("K2 servo protection unverified; run K_SERVO_INIT")
        toolhead = self.printer.lookup_object("toolhead")
        toolhead.wait_moves()
        self._assert_healthy()
        axes = [axis for axis in "XYZ" if gcmd.get(axis, None) is not None]
        axes = axes or list("XYZ")
        safe_home = self.printer.lookup_object("safe_z_home")
        # Return to protected mode after each axis, including command errors.
        for axis in ("YX" if safe_home.home_y_before_x else "XY"):
            if axis not in axes:
                continue
            try:
                self._set_mode(("a", "b"), 1)
                self._check_stall_input(axis)
                self.previous_home(
                    gcmd.create_subcommand("G28", "G28", {axis: "0"})
                )
                toolhead.wait_moves()
            finally:
                try:
                    self._set_mode(("a", "b"), 2)
                except self.printer.command_error:
                    logging.exception("K2 servo protection restore failed")
                    self.printer.invoke_shutdown("K2 servo protection restore failed")
                    raise
        if "Z" in axes:
            self.previous_home(
                gcmd.create_subcommand("G28", "G28", {"Z": "0"})
            )


def load_config(config):
    return K2Servo(config)
