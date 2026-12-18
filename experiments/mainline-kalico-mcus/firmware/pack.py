#!/usr/bin/env python3
"""Pack or verify a K2 F021 MCU app, without invoking any device updater."""
import argparse
from pathlib import Path
import re
import struct
from binascii import crc_hqx

APP = 0x08003000
HEAD = 0x200
SIZE = struct.calcsize("<12sHI")
WINDOW = 20
# Name, initial stack pointer, available application flash, CRC polynomial.
TARGETS = {
    "main": (b"mcu0", 0x20010000, 512 * 1024 - 0x3000, 0x1021),
    "nozzle": (b"noz0", 0x20008000, 128 * 1024 - 0x3000, 0x8005),
}


def checksum(image, poly):
    masked = image[: HEAD + 12] + bytes(6) + image[HEAD + SIZE :]
    if poly == 0x1021:
        return crc_hqx(masked, 0)
    crc = 0
    for byte in masked:
        crc ^= byte << 8
        for _ in range(8):
            crc = ((crc << 1) ^ (poly if crc & 0x8000 else 0)) & 0xffff
    return crc


def check_vectors(image, target):
    _, sp_expected, cap, _ = TARGETS[target]
    if not HEAD + WINDOW < len(image) <= cap:
        raise ValueError("image exceeds target limits or is too short")
    sp, reset = struct.unpack_from("<II", image)
    if sp != sp_expected or not reset & 1 or not (
        APP + HEAD + SIZE <= reset - 1 < APP + len(image)
    ):
        raise ValueError("wrong target, stack pointer, or application address")


def verify(image, target):
    check_vectors(image, target)
    code, _, _, poly = TARGETS[target]
    name, crc, length = struct.unpack_from("<12sHI", image, HEAD)
    if not re.fullmatch(code + rb"_[0-9]{3}_[0-9]{3}", name):
        raise ValueError("wrong app type or metadata fields")
    if length != len(image) or crc != checksum(image, poly):
        raise ValueError("CRC or full 32-bit image length mismatch")
    return name.decode("ascii"), crc, length


def pack(raw, target, version, reserved="000"):
    check_vectors(raw, target)
    if raw[HEAD : HEAD + WINDOW] != b"\xff" * WINDOW:
        raise ValueError("missing 20-byte linker placeholder; refusing to overwrite")
    if not re.fullmatch(r"[0-9]{3}", version) or not re.fullmatch(r"[0-9]{3}", reserved):
        raise ValueError("version and reserved must each be three ASCII digits")
    code, _, _, poly = TARGETS[target]
    name = b"_".join((code, version.encode("ascii"), reserved.encode("ascii")))
    image = bytearray(raw)
    struct.pack_into("<12sHI", image, HEAD, name, 0, 0)
    crc = checksum(image, poly)
    struct.pack_into("<HI", image, HEAD + 12, crc, len(image))
    result = bytes(image)
    verify(result, target)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    for action in ("verify", "pack"):
        cmd = sub.add_parser(action)
        cmd.add_argument("target", choices=TARGETS)
        cmd.add_argument("image", type=Path)
        if action == "pack":
            cmd.add_argument("output", type=Path)
            cmd.add_argument("--version", required=True)
    args = parser.parse_args()
    try:
        data = args.image.read_bytes()
        if args.action == "pack":
            data = pack(data, args.target, args.version)
            with args.output.open("xb") as f:
                f.write(data)
        name, crc, length = verify(data, args.target)
        print(f"{name}: CRC {crc:04x}, {length} bytes")
    except (ValueError, OSError) as exc:
        parser.exit(1, f"{exc}\n")


if __name__ == "__main__":
    main()
