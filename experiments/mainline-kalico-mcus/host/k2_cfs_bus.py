# SPDX-License-Identifier: GPL-3.0-only
"""Single F021 CFS box on the same serial owner as the XY servos."""

from .k2_servo import crc8, frame

# Read-only commands from K2-OpenKlipper docs/CFS-PROTOCOL.md.
READ = frozenset((0x02, 0x03, 0x05, 0x08, 0x0a, 0x0c, 0x14, 0x15))


def select_reply(raw, request, addresses):
    for i, byte in enumerate(raw):
        if byte != 0xf7 or len(raw) - i < 6:
            continue
        length = raw[i + 2]
        end = i + 3 + length
        if length < 3 or end > len(raw) or raw[i + 1] not in addresses:
            continue
        data = raw[i:end]
        if data == request or data[4] != request[4]:
            continue
        if crc8(data[2:-1]) == data[-1]:
            return data
    return None


def identity(response, opcode):
    p = response[3:-1]
    if len(p) >= 16 and p[:3] == bytes((0, opcode, 1)) and any(p[4:16]):
        return p[3], p[4:16]
    return None


class CFSBus:
    def __init__(self, servo, addr, actuation):
        self.servo = servo
        self.addr = addr
        self.actuation = actuation
        self.cfs_detected = None
        self.cfs_found_uniid = None

    def _send(self, addr, payload, timeout, addresses):
        tx = frame(addr, bytes(payload))
        rx = self.servo.shared_xfer(
            tx, lambda raw: select_reply(raw, tx, addresses), timeout, 258
        )
        return tx, rx or b""

    def xfer(self, addr, payload, read_len=64, timeout=0.2):
        # Transport frames are at most 258 bytes, even for RFID reads.
        if (addr != self.addr or len(payload) < 2
                or (payload[0] != 0xff and tuple(payload) != (0, 0xa2))):
            raise self.servo.printer.command_error("CFS invalid device request")
        read_only = tuple(payload) in ((0, 0xa2), (0xff, 0x0e, 1)) or (
            payload[0] == 0xff and payload[1] in READ
        )
        if not read_only:
            safe_stop = tuple(payload) in ((0xff, 0x0f, 1), (0xff, 4, 0, 1))
            if not self.actuation or (not self.servo.ready and not safe_stop):
                raise self.servo.printer.command_error(
                    "CFS actuation requires commissioning and verified servos"
                )
        return self._send(addr, payload, min(timeout, 150.), (addr,))

    def address_cfs(self):
        # Explicit operator command only. Do not broadcast loader/flash commands.
        self.cfs_detected = False
        self.cfs_found_uniid = None
        existing = identity(self.xfer(self.addr, (0, 0xa2))[1], 0xa2)
        if existing is None:
            if not self.servo.ready:
                raise self.servo.printer.command_error(
                    "Run K_SERVO_INIT before assigning an unaddressed CFS"
                )
            discovered = self._send(0xfe, (0, 0xa1, 0xfe, 0xfe), 1.,
                                    (0xfe, self.addr))[1]
            dev = identity(discovered, 0xa1)
            if dev is None or dev[0] != 0:
                return False
            self._send(0xfe, (0, 0xa0, self.addr, *dev[1]), .2,
                       (0xfe, self.addr))
            self.servo._pause(.5)
            existing = identity(self.xfer(self.addr, (0, 0xa2))[1], 0xa2)
            if existing != dev:
                return False
        if existing[0] != 0:
            return False
        self.cfs_detected = True
        self.cfs_found_uniid = existing[1]
        return True
